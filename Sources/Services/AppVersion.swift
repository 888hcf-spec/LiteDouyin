import Foundation

/// Single source of truth for the displayed app version: always read from
/// the bundle (CFBundleShortVersionString / CFBundleVersion, injected from
/// project.yml MARKETING_VERSION / CURRENT_PROJECT_VERSION). Never hardcode
/// a version string in a view — that is how Settings showed 1.1.0 inside
/// the v1.1.2 IPA.
enum AppVersion {
    static func marketing(info: [String: Any]?) -> String {
        let value = (info?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "未知" : value
    }

    static func build(info: [String: Any]?) -> String {
        let value = (info?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "未知" : value
    }

    static func display(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        "\(marketing(info: info)) (\(build(info: info)))"
    }
}
