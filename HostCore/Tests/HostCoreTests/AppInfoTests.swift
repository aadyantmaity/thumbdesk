import Testing

@testable import HostCore

@Test func titleIncludesVersion() {
    let info = AppInfo(infoDictionary: [
        "CFBundleName": "Lapkite", "CFBundleShortVersionString": "0.1.0",
    ])
    #expect(info.title == "Lapkite 0.1.0")
}

@Test func titleWorksWithoutBundleValues() {
    #expect(AppInfo(infoDictionary: [:]).title == "Lapkite")
}
