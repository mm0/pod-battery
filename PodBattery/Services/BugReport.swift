import AppKit

enum BugReport {
    private static let newIssueURL = "https://github.com/mm0/pod-battery/issues/new"

    static func open() {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let osVersion  = ProcessInfo.processInfo.operatingSystemVersionString

        let title = "Bug report — v\(appVersion)"
        let body = """
            App version: \(appVersion)
            macOS: \(osVersion)

            Describe what happened:


            Steps to reproduce:
            1.
            2.

            Expected behaviour:


            Actual behaviour:

            """

        var components = URLComponents(string: newIssueURL)!
        components.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body",  value: body)
        ]

        if let url = components.url {
            NSWorkspace.shared.open(url)
        }
    }
}
