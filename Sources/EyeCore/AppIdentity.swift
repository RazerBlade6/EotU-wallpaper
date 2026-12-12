/// The app's fixed identity.
///
/// `bundleIdentifier` must never change: the system audio-capture permission and the
/// login item are tied to it, and changing it silently orphans both.
public enum AppIdentity {
    public static let name = "Eye of the Universe"
    public static let bundleIdentifier = "local.eotu.wallpaper"
}
