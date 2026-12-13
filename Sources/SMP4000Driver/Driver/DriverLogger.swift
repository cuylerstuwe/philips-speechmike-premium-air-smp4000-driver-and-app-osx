import Foundation

/// Lightweight diagnostic file logger writing to ~/Library/Logs/SpeechMikeAir.log.
public enum DriverLogger {
    private static let queue = DispatchQueue(label: "com.local.SpeechMikeAir.logger")

    public static var logFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/SpeechMikeAir.log")
    }

    public static func log(_ category: String, _ message: String) {
        let ts = Date().formatted(.iso8601)
        let line = "[\(ts)] [\(category)] \(message)\n"
        queue.async {
            let url = logFileURL
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: url.path) {
                if let handle = try? FileHandle(forWritingTo: url) {
                    _ = try? handle.seekToEnd()
                    if let data = line.data(using: .utf8) {
                        try? handle.write(contentsOf: data)
                    }
                    try? handle.close()
                }
            } else {
                try? line.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }
}
