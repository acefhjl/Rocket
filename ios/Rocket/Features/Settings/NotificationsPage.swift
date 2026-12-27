import RocketCore
import SwiftUI
import UserNotifications

/// How Rocket tells you the AI is done: on this iPhone while Rocket is there, and from its computer when it isn't.
struct NotificationsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var awake = StayAwake.shared.allowed
    @State private var busy = false
    @State private var tested: Bool?

    var body: some View {
        RKForm {
            here
            closed
        }
        .pageHeader("Notifications", leading: .back)
        .task {
            await Notifier.shared.look()
            await model.loadAlerts()
        }
    }

    private var here: some View {
        VStack(alignment: .leading, spacing: 9) {
            RKGroup {
                Button(action: settings) {
                    RKRow(icon: "bell", title: "On this iPhone", value: model.canNotify == true ? "On" : "Off", valueColor: model.canNotify == true ? nil : .need, accessory: .external)
                }
                .accessibilityIdentifier("notificationsOnPhone")
                RKDivider()
                HStack(spacing: 14) {
                    Image(ic: "clock").icon(24).foregroundStyle(Color.soft)
                    Toggle("Stay awake while the AI works", isOn: $awake).tkFont(17).foregroundStyle(Color.ink).toggleStyle(RowToggle())
                }
                .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 54)
            }
            .buttonStyle(.plain)
            RKFootnote(model.canNotify == false
                       ? "Notifications are switched off for Rocket. Tap the first line, then Notifications, and allow them."
                       : "You hear it the moment the AI is done, needs you or couldn’t finish, also with the phone locked. Staying awake for that uses some battery.")
        }
        .onChange(of: awake) { _, on in StayAwake.shared.allowed = on }
    }

    @ViewBuilder private var closed: some View {
        let on = model.alerts?.on == true
        VStack(alignment: .leading, spacing: 9) {
            Text("When Rocket is closed").tkFont(15).foregroundStyle(Color.soft).padding(.horizontal, 8).padding(.top, 6)
            if on {
                RKGroup {
                    RKRow(icon: "bell", title: "Alerts", value: "On", accessory: .plain)
                    RKDivider()
                    Button { run { tested = await model.testAlert() } } label: {
                        RKRow(icon: "send", title: "Send a test", value: busy ? "Sending…" : tested == true ? "Sent" : tested == false ? "Didn’t go out" : nil,
                              valueColor: tested == false && !busy ? .need : nil, accessory: .plain)
                    }
                    .accessibilityIdentifier("testAlert")
                    RKDivider()
                    Button { run { await model.alertsOff(); tested = nil } } label: { RKRow(icon: "close", title: "Turn off", accessory: .plain) }
                }
                .buttonStyle(.plain).disabled(busy)
                if let p = model.alerts?.problem { QuietNote(text: p) }
                RKFootnote("Rocket’s computer sends them, so they also come when you’ve swiped Rocket away or restarted your iPhone. Keep the Rocket alerts icon on your Home Screen.")
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    NumberedSteps(steps: ["Tap Turn on. A page opens.", "On that page, tap Share, then Add to Home Screen.", "Open Rocket alerts from your Home Screen and tap Turn on."])
                    Button { run { if let u = await model.alertsLink() { openURL(u) } } } label: { if busy { ProgressView() } else { Text("Turn on") } }
                        .buttonStyle(AccentButtonStyle()).disabled(busy).accessibilityIdentifier("turnOnAlerts")
                }
                .card()
                if let p = model.alerts?.problem { QuietNote(text: p) }
                RKFootnote("Once is enough. Then Rocket’s computer tells you itself, also when you’ve swiped Rocket away.")
            }
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }

    /// iOS asks once; after that it's a switch in the iPhone's own settings.
    private func settings() {
        guard model.canNotify == nil else {
            if let u = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(u) }
            return
        }
        Task { _ = await BackgroundWork.requestNotificationPermission(); await Notifier.shared.look() }
    }
}
