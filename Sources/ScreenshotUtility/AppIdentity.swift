/// The bundle identifier, executable and preference keys stay stable across
/// the rename. The updater in older builds expects the original executable.
enum AppIdentity {
    static let name = "Screenshot Utility"
    static let bundleName = name + ".app"
    static let legacyName = "SnipGoat"
    static let legacyBundleName = legacyName + ".app"
}
