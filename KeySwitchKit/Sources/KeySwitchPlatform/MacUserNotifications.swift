import Foundation
import UserNotifications

@MainActor
public final class MacCleaningNotifications: NSObject, UNUserNotificationCenterDelegate {
    private let center: UNUserNotificationCenter

    public override init() {
        center = .current()
        super.init()
        center.delegate = self
    }

    public func postCompletion(for reason: MacCleaningInputEnd) async {
        await Self.deliver(
            for: reason,
            authorization: { await self.center.notificationSettings().authorizationStatus },
            request: { try await self.center.requestAuthorization(options: [.alert]) },
            enqueue: {
                let content = UNMutableNotificationContent()
                content.title = String(localized: "Cleaning complete")
                content.body = String(localized: "Your keyboard and trackpad are ready to use.")
                try await self.center.add(UNNotificationRequest(
                    identifier: UUID().uuidString, content: content, trigger: nil
                ))
            }
        )
    }

    package static func deliver(
        for reason: MacCleaningInputEnd,
        authorization: () async -> UNAuthorizationStatus,
        request: () async throws -> Bool,
        enqueue: () async throws -> Void
    ) async {
        guard reason == .expired || reason == .unlocked else { return }
        do {
            switch await authorization() {
            case .authorized, .provisional:
                break
            case .notDetermined:
                guard try await request() else { return }
            default:
                return
            }
            try await enqueue()
        } catch {
            // Input has already been restored. Notification failures never affect cleaning.
        }
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
