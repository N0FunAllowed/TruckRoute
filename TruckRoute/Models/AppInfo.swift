import Foundation

enum AppInfo {
    /// "1.0 (11)": the marketing version and the build, as TestFlight and the
    /// App Store show them, so a report can say exactly which one it's about.
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}
