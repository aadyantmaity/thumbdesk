import Foundation

/// The phone page, read once at launch. Only these files can ever be served.
struct WebPage: Sendable {
    struct File: Equatable, Sendable {
        var type: String
        var data: Data
    }

    private(set) var files: [String: File] = [:]

    private static let types = [
        "html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8",
        "js": "text/javascript; charset=utf-8", "png": "image/png",
    ]

    init(directory: URL) throws {
        try add("index.html", in: directory)
        // For the Home Screen.
        try add("icon.png", in: directory)
        for folder in ["css", "js"] {
            let names = try FileManager.default.contentsOfDirectory(
                atPath: directory.appending(path: folder).path)
            for name in names { try add("\(folder)/\(name)", in: directory) }
        }
        files["/"] = files["/index.html"]
    }

    private mutating func add(_ path: String, in directory: URL) throws {
        let url = directory.appending(path: path)
        guard let type = Self.types[url.pathExtension] else { return }
        files["/" + path] = File(type: type, data: try Data(contentsOf: url))
    }
}
