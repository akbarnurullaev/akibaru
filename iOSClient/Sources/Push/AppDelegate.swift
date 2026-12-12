import SharedKit
import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        registerNotificationCategories(on: center)

        center.requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
            if let error {
                AkibaruLogger.shared.warning(.push, "Notification authorization error: \(error.localizedDescription)")
            } else {
                AkibaruLogger.shared.info(.push, "Notification permission granted: \(granted)")
            }
            guard granted else { return }
            DispatchQueue.main.async {
                application.registerForRemoteNotifications()
            }
        }

        if let remoteNotification = launchOptions?[.remoteNotification] as? [AnyHashable: Any],
           let sessionName = APNsPayloadKeys.extractSessionName(from: remoteNotification) {
            AkibaruLogger.shared.info(.push, "Launched from APNs notification for session '\(sessionName)'")
            Task { @MainActor in
                AkibaruConnection.shared.openSessionFromNotification(named: sessionName)
            }
        }

        return true
    }

    private func registerNotificationCategories(on center: UNUserNotificationCenter) {
        let approveAction = UNNotificationAction(
            identifier: APNsActionIdentifier.approve,
            title: "Approve (y)",
            // Akibaru Guard: approving from the lock screen requires unlocking the phone first.
            options: [.authenticationRequired]
        )
        let denyAction = UNNotificationAction(
            identifier: APNsActionIdentifier.deny,
            title: "Deny (n)",
            options: [.destructive]
        )
        let replyAction = UNTextInputNotificationAction(
            identifier: APNsActionIdentifier.reply,
            title: "Reply…",
            options: [],
            textInputButtonTitle: "Send",
            textInputPlaceholder: "Message to agent…"
        )

        let agentPromptCategory = UNNotificationCategory(
            identifier: APNsNotificationCategory.agentPrompt,
            actions: [approveAction, denyAction, replyAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([agentPromptCategory])
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let hexToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        #if DEBUG
        let isSandbox = true
        #else
        let isSandbox = false
        #endif

        AkibaruLogger.shared.info(.push, "Registered APNs device token (\(hexToken.prefix(8))…, sandbox=\(isSandbox))")
        Task { @MainActor in
            AkibaruConnection.shared.registerAPNsToken(hexToken, isSandbox: isSandbox)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        AkibaruLogger.shared.debug(.push, "APNs registration unavailable: \(error.localizedDescription)")
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let userInfo = notification.request.content.userInfo
        let sessionName = APNsPayloadKeys.extractSessionName(from: userInfo)
        let currentlyViewing = await MainActor.run {
            AkibaruConnection.shared.activeSessionName == sessionName && sessionName != nil
        }
        return currentlyViewing ? [] : [.banner, .sound, .badge]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard let sessionName = APNsPayloadKeys.extractSessionName(from: userInfo) else {
            return
        }

        switch response.actionIdentifier {
        case APNsActionIdentifier.approve:
            AkibaruLogger.shared.info(.push, "Lock-screen Approve action for '\(sessionName)'")
            _ = await BackgroundActionSender.sendPTYInput(sessionName: sessionName, input: "y\r")

        case APNsActionIdentifier.deny:
            AkibaruLogger.shared.info(.push, "Lock-screen Deny action for '\(sessionName)'")
            _ = await BackgroundActionSender.sendPTYInput(sessionName: sessionName, input: "n\r")

        case APNsActionIdentifier.reply:
            if let textResponse = response as? UNTextInputNotificationResponse {
                let text = textResponse.userText
                AkibaruLogger.shared.info(.push, "Lock-screen Reply action for '\(sessionName)' (\(text.count) chars)")
                _ = await BackgroundActionSender.sendPTYInput(sessionName: sessionName, input: "\(text)\r")
            }

        case UNNotificationDefaultActionIdentifier:
            AkibaruLogger.shared.info(.push, "Tapped APNs notification -> opening session '\(sessionName)'")
            await MainActor.run {
                AkibaruConnection.shared.openSessionFromNotification(named: sessionName)
            }

        default:
            break
        }
    }
}
