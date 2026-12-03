import Foundation
import UserNotifications

/// Everything LayoutFlip posts to Notification Center. One object, because the center has one delegate.
@MainActor
public final class MacUserNotifications: NSObject, UNUserNotificationCenterDelegate {
    private let center: UNUserNotificationCenter
    /// Called when the user clicks the notification about seasonal effects.
    public var onOpenSeasonalEffects: (@MainActor () -> Void)?

    private nonisolated static let seasonIdentifier = "seasonalEffects.available"

    public override init() {
        center = .current()
        super.init()
        center.delegate = self
    }

    public func postCleaningCompletion(for reason: MacCleaningInputEnd) async {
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

    /// Tells the user that the garland and the snow can be turned on. Returns whether it was handed to the system.
    public func postSeasonalEffectsAvailable() async -> Bool {
        await Self.deliver(
            authorization: { await self.center.notificationSettings().authorizationStatus },
            request: { try await self.center.requestAuthorization(options: [.alert]) },
            enqueue: {
                let content = UNMutableNotificationContent()
                content.title = String(localized: "Garland and snow are available")
                content.body = String(localized: "Turn them on in the LayoutFlip menu.")
                // A fixed identifier replaces an earlier copy instead of stacking a second one.
                try await self.center.add(UNNotificationRequest(
                    identifier: Self.seasonIdentifier, content: content, trigger: nil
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
        // Input has already been restored. Notification failures never affect cleaning.
        _ = await deliver(authorization: authorization, request: request, enqueue: enqueue)
    }

    /// Asks for permission the first time, never again after a refusal. Returns whether `enqueue` succeeded.
    package static func deliver(
        authorization: () async -> UNAuthorizationStatus,
        request: () async throws -> Bool,
        enqueue: () async throws -> Void
    ) async -> Bool {
        do {
            switch await authorization() {
            case .authorized, .provisional:
                break
            case .notDetermined:
                guard try await request() else { return false }
            default:
                return false
            }
            try await enqueue()
            return true
        } catch {
            return false
        }
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let opensSeasonalEffects = response.notification.request.identifier == Self.seasonIdentifier
            && response.actionIdentifier == UNNotificationDefaultActionIdentifier
        guard opensSeasonalEffects else { return }
        await MainActor.run { self.onOpenSeasonalEffects?() }
    }
}
