// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpeechMikeAir",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SMP4000Driver", targets: ["SMP4000Driver"]),
        .executable(name: "smp4000ctl", targets: ["smp4000ctl"]),
        .executable(name: "SpeechMikeAir", targets: ["SpeechMikeAirApp"]),
    ],
    targets: [
        .target(
            name: "SMP4000Driver",
            path: "Sources/SMP4000Driver",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("Speech"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
            ]
        ),
        .executableTarget(
            name: "smp4000ctl",
            dependencies: ["SMP4000Driver"],
            path: "Sources/smp4000ctl"
        ),
        .executableTarget(
            name: "SpeechMikeAirApp",
            dependencies: ["SMP4000Driver"],
            path: "Sources/SpeechMikeAirApp"
        ),
        .testTarget(
            name: "SMP4000DriverTests",
            dependencies: ["SMP4000Driver"],
            path: "Tests/SMP4000DriverTests"
        ),
    ]
)
