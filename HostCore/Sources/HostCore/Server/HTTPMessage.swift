import Foundation

struct HTTPRequest: Equatable, Sendable {
    var method: String
    /// Without the part after "?".
    var path: String
    /// Names in lowercase.
    var headers: [String: String] = [:]
    var body = Data()
    /// The sender's address, without the port.
    var sender = ""
}

struct HTTPResponse: Equatable, Sendable {
    var status: Int
    var headers: [String: String] = [:]
    var body = Data()

    private static let phrases = [
        200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed",
        413: "Payload Too Large", 429: "Too Many Requests", 431: "Request Header Fields Too Large",
        500: "Internal Server Error", 503: "Service Unavailable",
    ]

    func data(keepsOpen: Bool) -> Data {
        var head = "HTTP/1.1 \(status) \(Self.phrases[status] ?? "Error")\r\n"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(body.count)\r\nConnection: \(keepsOpen ? "keep-alive" : "close")\r\n\r\n"
        return Data(head.utf8) + body
    }
}

/// Collects one request. Strict on purpose: browsers send simple requests, and anything unclear could
/// be read in two ways, which hides a second request in the first.
struct HTTPReader {
    static let maxHead = 16 * 1024
    static let maxBody = 64 * 1024

    struct Refused: Error, Equatable { var status: Int }

    private var received = Data()
    private var request: HTTPRequest?
    private var length = 0
    /// Up to here there is no end of the headers, so a slow sender costs no repeated work.
    private var searched = 0

    var isEmpty: Bool { received.isEmpty && request == nil }

    /// Returns the request when it is complete.
    mutating func add(_ data: Data) throws -> HTTPRequest? {
        received.append(data)
        if request == nil {
            let end = Data("\r\n\r\n".utf8)
            let from = received.startIndex + max(0, searched - 3)
            guard let mark = received.range(of: end, in: from..<received.endIndex) else {
                searched = received.count
                if received.count > Self.maxHead { throw Refused(status: 431) }
                return nil
            }
            guard mark.lowerBound - received.startIndex <= Self.maxHead else { throw Refused(status: 431) }
            let head = received[..<mark.lowerBound]
            (request, length) = try Self.read(head)
            received = Data(received[mark.upperBound...])
        }
        guard received.count >= length, var request else { return nil }
        // A browser waits for the answer before it sends more.
        guard received.count == length else { throw Refused(status: 400) }
        request.body = received
        self = HTTPReader()
        return request
    }

    private static func read(_ head: Data) throws -> (HTTPRequest, Int) {
        let bad = Refused(status: 400)
        guard head.allSatisfy({ $0 < 128 && ($0 >= 32 || $0 == 13 || $0 == 10 || $0 == 9) }) else { throw bad }
        let lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
        guard !lines.contains(where: { $0.utf8.contains(10) || $0.utf8.contains(13) }) else { throw bad }
        let first = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, !first[0].isEmpty, first[1].hasPrefix("/"), first[2] == "HTTP/1.1" else { throw bad }
        var request = HTTPRequest(
            method: String(first[0]), path: String(first[1].split(separator: "?", maxSplits: 1)[0]))
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { throw bad }
            let name = line[..<colon].lowercased()
            guard !name.contains(where: \.isWhitespace) else { throw bad }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            // Two different hosts or lengths would leave it open which one counts.
            guard request.headers.updateValue(value, forKey: name) == nil
                || !["host", "origin", "content-length", "content-type"].contains(name)
            else { throw bad }
        }
        guard request.headers["transfer-encoding"] == nil else { throw bad }
        guard let text = request.headers["content-length"] else { return (request, 0) }
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) else { throw bad }
        guard let length = Int(text), length <= maxBody else { throw Refused(status: 413) }
        return (request, length)
    }
}
