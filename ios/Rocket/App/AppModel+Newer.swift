import SwiftUI
import RocketCore

/// Rocket isn't in the App Store, so nothing told anyone that a newer one is out: on 27 December fixes were out for seven
/// hours while the phone still ran the version before them. Rocket now looks for itself and says so.
extension AppModel {
    /// Asks where the versions are published which one is the newest. Without your sign-in: that list is public.
    func lookForNewer(now: Date = Date()) async {
        guard !demo, newerLooked.map({ now.timeIntervalSince($0) >= NewerVersion.every }) != false else { return }
        var ask = URLRequest(url: NewerVersion.address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        ask.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // Not reached, or a new version is being put there this very moment: the next time Rocket is opened asks again.
        guard let (data, answer) = try? await URLSession.shared.data(for: ask), (answer as? HTTPURLResponse)?.statusCode == 200,
              let release = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        newer = NewerVersion.read(release, current: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
        newerLooked = now
    }
}

/// "A newer Rocket is out", over the message box.
struct NewerNote: View {
    let newer: NewerVersion
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        DockNote(ic: "phone", text: "A newer Rocket is out (1.0.\(newer.build))", color: .need, action: "Get it", run: { openURL(newer.url) },
                 hide: { model.newerHidden = newer.build })
            .accessibilityIdentifier("newerVersion")
    }
}
