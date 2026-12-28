import AppKit

/// Quits and reopens the app, so macOS applies a new Screen Recording permission.
@MainActor
enum Relauncher {
    /// Tells the new instance to show the Screen Recording window again.
    nonisolated static let showPermissionArgument = "--show-screen-recording"

    /// A small shell process outlives the app, waits until the app is gone, then opens it.
    /// `open -n` is safe because the old instance has ended by then. It avoids macOS
    /// trying to bring forward an instance that has only just quit.
    static func relaunch() throws {
        let script = """
            tries=0
            while kill -0 "$1" 2>/dev/null; do
              tries=$((tries + 1))
              [ "$tries" -gt 300 ] && exit 1
              sleep 0.1
            done
            exec /usr/bin/open -n "$2" --args "$3"
            """
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c", script, "sh",
            String(ProcessInfo.processInfo.processIdentifier),
            Bundle.main.bundlePath,
            showPermissionArgument,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        NSApplication.shared.terminate(nil)
    }
}
