/// The app name and version shown in the menu.
public struct AppInfo: Equatable, Sendable {
    public let name: String
    public let version: String?

    public init(infoDictionary: [String: Any]) {
        name = infoDictionary["CFBundleName"] as? String ?? "Thumbdesk"
        version = infoDictionary["CFBundleShortVersionString"] as? String
    }

    public var title: String {
        guard let version else { return name }
        return "\(name) \(version)"
    }
}
