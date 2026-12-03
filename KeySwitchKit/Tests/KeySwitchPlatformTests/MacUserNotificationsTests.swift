import KeySwitchPlatform
import Testing
import UserNotifications

@MainActor
@Test(arguments: [MacCleaningInputEnd.expired, .unlocked])
func authorizedCompletionSchedulesJustOneNotification(reason: MacCleaningInputEnd) async {
    var requests = 0
    var scheduled = 0
    await MacCleaningNotifications.deliver(
        for: reason, authorization: { .authorized },
        request: { requests += 1; return true }, enqueue: { scheduled += 1 }
    )
    #expect(requests == 0)
    #expect(scheduled == 1)
}

@MainActor
@Test(arguments: [true, false])
func firstCompletionSchedulesOnlyAfterPermissionIsGranted(granted: Bool) async {
    var requests = 0
    var scheduled = 0
    await MacCleaningNotifications.deliver(
        for: .expired, authorization: { .notDetermined },
        request: { requests += 1; return granted }, enqueue: { scheduled += 1 }
    )
    #expect(requests == 1)
    #expect(scheduled == (granted ? 1 : 0))
}

@MainActor
@Test(arguments: [MacCleaningInputEnd.cancelled, .sleep, .sessionChanged, .inputAccessLost, .filterDisabled])
func abortedCleaningDoesNotRequestOrScheduleNotifications(reason: MacCleaningInputEnd) async {
    var authorizationReads = 0
    var scheduled = 0
    await MacCleaningNotifications.deliver(
        for: reason, authorization: { authorizationReads += 1; return .notDetermined },
        request: { true }, enqueue: { scheduled += 1 }
    )
    #expect(authorizationReads == 0)
    #expect(scheduled == 0)
}

@MainActor
@Test
func disabledNotificationsNeverScheduleOrRequestPermissionAgain() async {
    var requests = 0
    var scheduled = 0
    await MacCleaningNotifications.deliver(
        for: .unlocked, authorization: { .denied },
        request: { requests += 1; return true }, enqueue: { scheduled += 1 }
    )
    #expect(requests == 0)
    #expect(scheduled == 0)
}
