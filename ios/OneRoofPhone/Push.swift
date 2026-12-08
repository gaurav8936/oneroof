import SwiftUI
import UIKit
import UserNotifications

// LAB-2658 · Alerts when a session needs you or finishes, sent by the Mac itself to Apple's push service (no server
// of ours). The phone registers its device token with the bridge; a tap opens that session; Allow / Deny on a
// two-choice question answers it from the Lock Screen (LAB-2659), never "always".

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static var model: AppModel?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        let allow = UNNotificationAction(identifier: "ALLOW", title: "Allow once", options: [.authenticationRequired])
        let deny = UNNotificationAction(identifier: "DENY", title: "Deny", options: [.destructive, .authenticationRequired])
        let open = UNNotificationAction(identifier: "OPEN", title: "Open", options: [.foreground])
        c.setNotificationCategories([
            UNNotificationCategory(identifier: "QUESTION", actions: [allow, deny, open], intentIdentifiers: []),
            UNNotificationCategory(identifier: "QUESTION_OPEN", actions: [open], intentIdentifiers: []),
            // LAB-2778: a risky question has no Allow on the alert; yes is given in the app, behind Face ID.
            UNNotificationCategory(identifier: "QUESTION_RISKY", actions: [deny, open], intentIdentifiers: []),
            UNNotificationCategory(identifier: "FILE", actions: [open], intentIdentifiers: []),   // LAB-2830
        ])
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in
            Push.shared.deviceToken = hex
            await Push.shared.registerWithMacs()
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in Push.shared.lastError = error.localizedDescription }
    }

    /// In front: no banner for the session already on screen.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        let sid = n.request.content.userInfo["sid"] as? String
        let showing = await MainActor.run { Push.shared.onScreen }
        return sid != nil && sid == showing ? [] : [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        if let file = r.notification.request.content.userInfo["file"] as? String {   // LAB-2830: open the file
            await MainActor.run { Self.model?.openFile = file }
            return
        }
        guard let sid = r.notification.request.content.userInfo["sid"] as? String else { return }
        switch r.actionIdentifier {
        case "ALLOW", "DENY":
            await MainActor.run { _ = Push.shared }   // keep the model alive
            guard let client = await MainActor.run(body: { Self.model?.client }) else { return }
            guard let q = try? await client.question(sid) else { return }
            if r.actionIdentifier == "ALLOW", q.isRisky {   // LAB-2778: never approve a risky command from the alert
                await MainActor.run { Self.model?.openSessionId = sid }
                return
            }
            let pick: Question.Choice? = r.actionIdentifier == "ALLOW"
                ? q.choices.first { $0.safe == true }
                : q.choices.first { $0.label.lowercased().hasPrefix("no") || $0.label.lowercased().contains("deny") }
            if let pick { try? await client.answer(sid, pick) }
        default:
            await MainActor.run { Self.model?.openSessionId = sid }
        }
    }
}

@MainActor @Observable
final class Push {
    static let shared = Push()
    /// LAB-2790: only the build with the Push Notifications capability (project-push.yml) can receive alerts. The plain
    /// App Store build neither asks for notification permission nor shows the Alerts settings.
    #if PUSH_ENABLED
    static let available = true
    #else
    static let available = false
    #endif
    var deviceToken: String?
    var lastError: String?
    var authorized = false
    var macState: PushState?
    var onScreen: String?          // the session open on the phone right now
    var liveActivityToken: String? // LAB-2660

    @ObservationIgnored @AppStorage("pushNeedsYou") var needsYou = true
    @ObservationIgnored @AppStorage("pushFinished") var finished = true
    @ObservationIgnored @AppStorage("pushFiles") var files = true   // LAB-2830

    /// Asks once (after pairing), then registers for remote notifications every launch.
    func start() async {
        guard Self.available else { return }
        let c = UNUserNotificationCenter.current()
        let settings = await c.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            authorized = (try? await c.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        } else {
            authorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        }
        if authorized { UIApplication.shared.registerForRemoteNotifications() }
    }

    func registerWithMacs() async {
        guard let token = deviceToken, let model = AppDelegate.model else { return }
        #if DEBUG
        let sandbox = true
        #else
        let sandbox = false        // TestFlight and the App Store use Apple's production push service
        #endif
        for client in model.allClients where !client.pairing.isDemo {
            do {
                try await client.register(device: token, sandbox: sandbox, liveActivityToken: liveActivityToken,
                                          needsYou: needsYou, finished: finished, files: files)
                macState = try? await client.pushState()
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
        }
    }
}

/// Settings › Alerts.
struct AlertsSection: View {
    @State private var push = Push.shared
    @AppStorage("pushNeedsYou") private var needsYou = true
    @AppStorage("pushFinished") private var finished = true
    @AppStorage("pushFiles") private var files = true

    var body: some View {
        Section {
            Toggle("When a session needs you", isOn: $needsYou)
            Toggle("When a session finishes", isOn: $finished)
            Toggle("When an agent sends you a file", isOn: $files)   // LAB-2830
            if !push.authorized {
                Button("Allow notifications") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
            }
            if let s = push.macState {
                LabeledContent("Mac sends alerts", value: !s.enabled ? "Not yet" : s.via == "relay" ? "Yes, sealed" : "Yes")
                if !s.enabled, let r = s.reason { Text(r).font(.caption).foregroundStyle(.secondary) }
            }
            if SharedDeviceKey.failures > 0 {   // LAB-2807: the extension could not open some alerts
                Text("\(SharedDeviceKey.failures) alert(s) could not be opened on this \(thisDevice) and showed a generic text. Pairing this \(thisDevice) again fixes it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let e = push.lastError { Text(e).font(.caption).foregroundStyle(.orange) }
        } header: { Text("Alerts") } footer: {
            // LAB-2807: the honest description for 1.1 (matches site/iphone/privacy.html and relay/README.md)
            Text(push.macState?.via == "mac"
                 ? "Your Mac sends these straight to Apple's push service with its own key. Nothing goes through a server of ours."
                 : "Your Mac sends these through our alert server with the text sealed to this \(thisDevice)'s key: the server and Apple see only \"A session needs you\". This \(thisDevice) opens the real text.")
        }
        .onChange(of: needsYou) { Task { await push.registerWithMacs() } }
        .onChange(of: finished) { Task { await push.registerWithMacs() } }
        .onChange(of: files) { Task { await push.registerWithMacs() } }
        .task { await push.start() }
    }
}
