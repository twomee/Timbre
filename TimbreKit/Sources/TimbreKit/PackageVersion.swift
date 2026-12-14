import Foundation

/// The version the app shows (About) and sends (the AutoEq User-Agent).
///
/// `control` is the single source. App/Makefile copies its `Version` (for
/// example `1.0.0~beta1`) into the built Info.plist as `TMBPackageVersion`,
/// and sets `CFBundleShortVersionString` to the numeric base (`1.0.0`), since
/// Apple's key must be dot-separated integers. A build without the key (the
/// Simulator) falls back to the short version.
public enum PackageVersion {
    public static let infoKey = "TMBPackageVersion"

    public static func resolve(info: [String: Any]) -> String? {
        if let full = info[infoKey] as? String, !full.isEmpty { return full }
        if let short = info["CFBundleShortVersionString"] as? String, !short.isEmpty {
            return short
        }
        return nil
    }

    public static func current(bundle: Bundle = .main) -> String? {
        resolve(info: bundle.infoDictionary ?? [:])
    }
}
