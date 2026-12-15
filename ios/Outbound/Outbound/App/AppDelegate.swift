import UIKit
import FirebaseMessaging
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, MessagingDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        PhoneWorkoutSessionCoordinator.shared.installMirroringHandler()
        UNUserNotificationCenter.current().delegate = self
        Messaging.messaging().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        Task { @MainActor in PushNotificationCoordinator.shared.receivedMessagingToken(fcmToken) }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        return [.banner, .sound, .badge]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        if userInfo["type"] as? String == WorkoutNotificationScheduler.notificationType {
            await MainActor.run {
                _ = WorkoutNotificationScheduler.shared.handleNotification(userInfo: userInfo)
            }
            return
        }
        if userInfo["type"] as? String == DogOutingReminderScheduler.notificationType {
            await MainActor.run { DogOutingReminderScheduler.shared.receive(userInfo: userInfo) }
            return
        }
        await MainActor.run { PushNotificationCoordinator.shared.receivedNotification(userInfo: userInfo) }
    }
}
