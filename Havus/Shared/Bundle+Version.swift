import Foundation

extension Bundle {
    /// Local Debug builds use a placeholder marketing version. Never report it as an installed release.
    var isDevelopmentBuild: Bool { bundleIdentifier == "id.nyetok.havus.debug" }

    var versionAndBuild: String? {
        let marketingVersion = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard let version = isDevelopmentBuild ? "Debug" : marketingVersion else { return nil }
        guard let build = object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return version }
        return "\(version) (\(build))"
    }
}
