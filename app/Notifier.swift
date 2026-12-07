// Hermetic notifier: a tiny background helper (Contents/Helpers/Hermetic Notifier.app) that posts
// Hermetic's notifications, so they carry Hermetic's name and icon instead of the engine's.
//   open -g "…/Hermetic Notifier.app" --args --title "…" --body "…"
// Clicking the notification opens Hermetic.

import AppKit
import UserNotifications

final class Notifier: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let args = CommandLine.arguments
        func arg(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        guard let title = arg("--title") else {
            // Launched by a click on an earlier notification: wait for the response, then leave.
            quit(after: 5)
            return
        }
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return self.quit(after: 0) }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = arg("--body") ?? ""
            let req = UNNotificationRequest(identifier: arg("--id") ?? UUID().uuidString, content: content, trigger: nil)
            center.add(req) { _ in self.quit(after: 30) } // stay a bit to handle a quick click
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let hermetic = Bundle.main.bundleURL // …/Hermetic.app/Contents/Helpers/Hermetic Notifier.app
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        NSWorkspace.shared.openApplication(at: hermetic, configuration: NSWorkspace.OpenConfiguration())
        done()
        quit(after: 1)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list])
    }

    func quit(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { NSApp.terminate(nil) }
    }
}

let app = NSApplication.shared
let delegate = Notifier()
app.delegate = delegate
app.setActivationPolicy(.prohibited)
app.run()
