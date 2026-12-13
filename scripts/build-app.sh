#!/usr/bin/env zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/SpeechMikeAir.app"
ICONSET="$DIST/AppIcon.iconset"
LAUNCH_AGENT="$HOME/Library/LaunchAgents/com.local.SpeechMikeAir.plist"

echo "==> Building release targets (SpeechMikeAir + smp4000ctl)..."
cd "$ROOT"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"

echo "==> Generating macOS .icns application icon..."
rm -rf "$ICONSET" "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swift "$ROOT/scripts/make-icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

echo "==> Assembling SpeechMikeAir.app bundle..."
cp "$BIN_DIR/SpeechMikeAir" "$APP/Contents/MacOS/SpeechMikeAir"
cp "$BIN_DIR/smp4000ctl" "$APP/Contents/MacOS/smp4000ctl"
chmod +x "$APP/Contents/MacOS/SpeechMikeAir" "$APP/Contents/MacOS/smp4000ctl"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>SpeechMike Air</string>
    <key>CFBundleExecutable</key>
    <string>SpeechMikeAir</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.SpeechMikeAir</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SpeechMike Air</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>SpeechMike Air monitors your SMP4000 microphone level and captures voice audio for built-in on-device dictation.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>SpeechMike Air uses Apple Speech recognition for built-in on-device dictation from your Philips SMP4000.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

# Auto-select a stable local/Apple code signing identity if available so macOS preserves TCC permissions across rebuilds
SIGN_ID="${SPEECHMIKE_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_ID" ]]; then
    DETECTED="$(security find-identity -v -p codesigning 2>/dev/null | grep -E 'SpeechMikeAir|Apple Development' | head -n 1 | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    if [[ -n "$DETECTED" ]]; then
        SIGN_ID="$DETECTED"
    else
        SIGN_ID="-"
    fi
fi

if [[ "$SIGN_ID" == "-" ]]; then
    echo "==> Code signing bundle (ad-hoc '-'; tip: create a 'SpeechMikeAir Local' Code Signing cert in Keychain Access to preserve TCC across rebuilds)..."
else
    echo "==> Code signing bundle with stable identity: $SIGN_ID"
fi
codesign --force --deep --sign "$SIGN_ID" "$APP"

echo "==> Built: $APP"

if [[ "${1:-}" == "--install" ]]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/SpeechMikeAir.app"
    cp -R "$APP" "$HOME/Applications/SpeechMikeAir.app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/SpeechMikeAir.app" || true
    echo "==> Installed app to $HOME/Applications/SpeechMikeAir.app"

    if [[ -d "$HOME/.local/bin" ]]; then
        ln -sf "$HOME/Applications/SpeechMikeAir.app/Contents/MacOS/smp4000ctl" "$HOME/.local/bin/smp4000ctl"
        echo "==> Linked CLI to $HOME/.local/bin/smp4000ctl"
    fi

    mkdir -p "$HOME/Library/LaunchAgents"
    cat > "$LAUNCH_AGENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.local.SpeechMikeAir</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/open</string>
        <string>-a</string>
        <string>$HOME/Applications/SpeechMikeAir.app</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
</dict>
</plist>
EOF
    echo "==> Installed LaunchAgent for login auto-start at $LAUNCH_AGENT"
fi
