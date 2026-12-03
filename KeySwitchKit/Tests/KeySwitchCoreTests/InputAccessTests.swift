import KeySwitchCore
import Testing

@Test(arguments: [false, true], [false, true])
func setupRequiresBothPermissions(canMonitorInput: Bool, canUseAccessibility: Bool) {
    let access = InputAccess(
        canMonitorInput: canMonitorInput,
        canUseAccessibility: canUseAccessibility
    )

    #expect(access.isReady == (canMonitorInput && canUseAccessibility))
}
