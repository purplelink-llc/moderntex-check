import Foundation

/// The app's version as seen by everything that reports it to the outside world.
///
/// `build.sh` is the single place a version number is authored; it lands in the bundle's
/// `CFBundleShortVersionString`. Three User-Agent strings used to hard-code the version
/// instead, so shipping 1.1.0 would still have told CrossRef, OpenAlex and Semantic Scholar
/// the old version and made server-side triage of a version-specific bug impossible. Every
/// outbound identification goes through here; a source lint in the tests keeps it that way.
public enum AppVersion {
    /// `CFBundleShortVersionString`, or "dev" outside a built bundle (tests, `swift run`).
    public static var short: String {
        let value = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return (value?.isEmpty == false) ? value! : "dev"
    }

    /// The User-Agent sent to academic APIs: `ModernTex/<version>`.
    public static var userAgent: String { "ModernTex/" + short }
}
