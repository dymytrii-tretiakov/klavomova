import AppKit
import Carbon
import KeySwitchCore
import KeySwitchPlatform
import KeySwitchUI
import Observation
import SwiftUI
import UniformTypeIdentifiers

@main
enum KlavomovaApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = KlavomovaAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class KlavomovaAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let inputAccess = MacInputAccess()
    private let exceptions = MacLayoutExceptions()
    private let profiles = MacLayoutApplicationProfiles()
    private let preferences = MacLayoutKeyboardPreferences()
    private let seasonal = MacSeasonalPreferences(now: KlavomovaAppDelegate.seasonalDate)
    private var sourceObserver: NSObjectProtocol?
    private var seasonObservers: [NSObjectProtocol] = []
    private let settingsState = SettingsNavigation()
    private let suggestionPanel = SuggestionPanel()
    private let statusPopover = StatusPopoverPanel()
    private let popoverLayout = StatusPopoverLayout()
    private var statusItem: NSStatusItem?
    private var statusPopoverOrigin: NSRunningApplication?
    private lazy var resources = MacResourceMonitor { [weak self] in self?.updateStatusButton() }
    private lazy var menuBarIcon: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "svg"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        image.size = NSSize(width: 16, height: 16)
        return image
    }()
    private var settingsWindow: NSWindow?
    private var settingsOrigin: NSRunningApplication?
    private var keyMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?
    private var suggestion: MacLayoutSuggestion?
    private var keyboardSession: KeyboardSession?
    private var expectedFocusReturn: (pid: pid_t, deadline: ContinuousClock.Instant)?
    private var cleaningSetupWindow: NSWindow?
    private var cleaningSetupOrigin: NSRunningApplication?
    private let cleaningSetup = CleaningSetupState()
    private var cleaningStartTask: Task<Void, Never>?
    private var cleaningWindows: [NSWindow] = []
    private var cleaningScreen: CleaningScreenModel?
    private var notifyCleaningCompletion = false
    private lazy var cleaningNotifications = MacCleaningNotifications()
    private lazy var cleaningInput = MacCleaningInputFilter(
        onProgress: { [weak self] in self?.cleaningScreen?.progress = $0 },
        onEnd: { [weak self] in self?.finishCleaning($0) }
    )
    private lazy var hotKey = MacLayoutHotKey { [weak self] in self?.handleHotKey() }
    private lazy var undoHotKey = MacLayoutHotKey { [weak self] in
        Task { @MainActor in self?.undoFromShortcut() }
    }
    private lazy var inputMonitor = MacLayoutInputMonitor(
        spelling: MacLayoutSpelling(),
        exceptions: exceptions, profiles: profiles,
        allowAutomaticReplacement: preferences.isAutomaticReplacementEnabled,
        onSuggestion: { [weak self] in self?.updateSuggestion($0) },
        suggestionOwnsClick: { [weak self] in self?.suggestionOwnsClick($0) == true },
        keyboardPanelOwnsKeys: { [weak self] in self?.suggestionPanel.isHandlingKeys == true },
        isRegisteredHotKey: { [weak self] code, flags in
            guard let self else { return false }
            return self.hotKey.matches(keyCode: code, flags: flags) || self.undoHotKey.matches(keyCode: code, flags: flags)
        },
        isExpectedPanelActivation: { [weak self] pid in self?.isExpectedPanelActivation(pid) == true }
    )

    private nonisolated static func seasonalDate() -> Date {
        #if DEBUG
        if let preview = UserDefaults.standard.string(forKey: "KlavomovaSeasonPreview") {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = .autoupdatingCurrent
            formatter.dateFormat = "yyyy-MM-dd HH"
            if let date = formatter.date(from: preview + " 12") { return date }
        }
        #endif
        return .now
    }

    private func refreshSeason() {
        let wasInSeason = seasonal.isInSeason
        seasonal.refreshSeason()
        if seasonal.isInSeason != wasInSeason { updateStatusButton() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        item.button?.target = self
        item.button?.action = #selector(openStatusItem)
        updateStatusButton()
        suggestionPanel.delegate = self
        statusPopover.delegate = self
        let popoverController = NSHostingController(rootView: ResourcePopoverContent(
            monitor: resources, seasonal: seasonal, layout: popoverLayout,
            settings: settingsState, preferences: preferences, exceptions: exceptions, profiles: profiles,
            resizePopover: { [weak self] in self?.updateStatusPopoverFrame() },
            selectLanguage: { [weak self] in self?.selectLayout($0) },
            performSetting: { [weak self] in self?.performSetting($0) },
            showActions: { [weak self] in self?.openKeyboardPanel(useStatusItem: true) },
            showCleaning: { [weak self] in self?.openCleaningSetup() },
            showSettings: { [weak self] in self?.openPopoverSettings() }
        ))
        popoverController.sizingOptions = []
        statusPopover.contentViewController = popoverController
        sourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPopoverLanguage() }
        }
        resources.start()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleSettingsKey(event)
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.frontmostApplicationChanged() }
        }
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            seasonObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.refreshSeason() }
            })
        }
        seasonObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refreshSeason() } })
        updateShortcutTitle()
        registerShortcut(preferences.hotKey, saving: false)
        try? undoHotKey.register(LayoutHotKey(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.control, .shift, .command]))
        inputMonitor.setPaused(preferences.isPaused)
        inputMonitor.start()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--test-cleaning-input") {
            // Let the shortcut or click used to launch the app finish before installing the filter.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                do { try self.startCleaningInput(for: .seconds(3), notify: false) }
                catch { NSLog("Cleaning input test could not start: %@", String(describing: error)) }
            }
        }
        #endif
    }

    private func openCleaningSetup() {
        guard !cleaningInput.isActive else { return }
        if let cleaningSetupWindow {
            NSApplication.shared.activate()
            cleaningSetupWindow.makeKeyAndOrderFront(nil)
            return
        }
        cleaningSetupOrigin = keyboardSession?.origin ?? statusPopoverOrigin ?? NSWorkspace.shared.frontmostApplication
        closeKeyboardPanel(discardSuggestion: true, restoreFocus: false)
        closeStatusPopover(restoreFocus: false)
        cleaningSetup.duration = .standard
        cleaningSetup.message = nil
        let controller = NSHostingController(rootView: CleaningSetupContent(
            state: cleaningSetup, seasonal: seasonal, start: { [weak self] in self?.beginCleaningFromSetup() },
            cancel: { [weak self] in self?.cleaningSetupWindow?.close() }
        ))
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.title = String(localized: "Keyboard Cleaning")
        window.delegate = self
        window.center()
        cleaningSetupWindow = window
        NSApplication.shared.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func beginCleaningFromSetup() {
        guard cleaningStartTask == nil, let window = cleaningSetupWindow else { return }
        cleaningSetup.isStarting = true
        cleaningSetup.message = nil
        let duration = cleaningSetup.duration.duration
        cleaningStartTask = Task { @MainActor [weak self, weak window] in
            guard let self, let window else { return }
            defer {
                self.cleaningStartTask = nil
                self.cleaningSetup.isStarting = false
            }
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(650))
            while !Task.isCancelled, self.cleaningSetupWindow === window {
                do throws(MacCleaningInputError) {
                    try self.startCleaningInput(for: duration, notify: true)
                    return
                } catch .controlsHeld where ContinuousClock.now < deadline {
                    // A default button may activate on Return down. Wait for the matching release.
                    try? await Task.sleep(for: .milliseconds(30))
                } catch {
                    self.cleaningSetup.message = self.cleaningError(error)
                    return
                }
            }
        }
    }

    private func startCleaningInput(for duration: Duration, notify: Bool) throws(MacCleaningInputError) {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { throw .filterUnavailable }
        try cleaningInput.start(for: duration)
        guard let deadline = cleaningInput.deadline else {
            cleaningInput.stop()
            throw .filterUnavailable
        }
        notifyCleaningCompletion = notify
        closeKeyboardPanel(discardSuggestion: true)
        closeStatusPopover()
        inputMonitor.setPaused(true)
        cleaningSetupWindow?.close()

        let model = CleaningScreenModel(deadline: deadline)
        cleaningScreen = model
        cleaningWindows = screens.map { screen in
            let window = NSPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            window.backgroundColor = .black
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.hasShadow = false
            window.hidesOnDeactivate = false
            window.ignoresMouseEvents = true
            window.contentView = NSHostingView(rootView: CleaningScreen(model: model))
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
    }

    private func finishCleaning(_ reason: MacCleaningInputEnd) {
        cleaningWindows.forEach { $0.orderOut(nil) }
        cleaningWindows.removeAll()
        cleaningScreen = nil
        inputMonitor.setPaused(preferences.isPaused)
        let notify = notifyCleaningCompletion
        notifyCleaningCompletion = false
        if notify, reason == .expired || reason == .unlocked {
            Task { @MainActor [weak self] in await self?.cleaningNotifications.postCompletion(for: reason) }
        }
    }

    private func cleaningError(_ error: MacCleaningInputError) -> String {
        switch error {
        case .controlsHeld: String(localized: "Release all keys and buttons, then try again.")
        case .inputAccessUnavailable: String(localized: "Cleaning requires Input Monitoring and Accessibility. Close any secure text field and try again.")
        case .alreadyRunning: String(localized: "Cleaning is already in progress.")
        case .invalidDuration, .filterUnavailable: String(localized: "Could not start Cleaning Mode. Try again.")
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        if cleaningInput.isActive { cleaningInput.stop() }
        if statusPopover.isVisible { updateStatusPopoverFrame() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refreshSeason()
        settingsState.access = inputAccess.currentAccess()
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleaningInput.stop()
        resources.stop()
        hotKey.stop()
        undoHotKey.stop()
        inputMonitor.stop()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let sourceObserver { DistributedNotificationCenter.default().removeObserver(sourceObserver) }
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        for observer in seasonObservers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === statusPopover {
            closeStatusPopover()
            return
        }
        guard notification.object as? NSWindow === suggestionPanel, !suggestionPanel.isKeyWindow else { return }
        closeKeyboardPanel(discardSuggestion: true, restoreFocus: false)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = cleaningSetupWindow, notification.object as? NSWindow === window {
            cleaningStartTask?.cancel()
            cleaningSetupWindow = nil
            let origin = cleaningSetupOrigin
            cleaningSetupOrigin = nil
            restoreIfKlavomovaHasFocus(origin)
            return
        }
        guard notification.object as? NSWindow === settingsWindow else { return }
        settingsState.isRecording = false
        let origin = settingsOrigin
        settingsOrigin = nil
        restoreIfKlavomovaHasFocus(origin)
    }

    @objc private func openStatusItem() {
        guard !cleaningInput.isActive else { return }
        if statusPopover.isVisible {
            closeStatusPopover()
        } else {
            showStatusPopover(statusPageForCurrentClick())
        }
    }

    private func statusPageForCurrentClick() -> StatusPopoverPage {
        guard !resources.enabled.isEmpty, let button = statusItem?.button,
              let event = NSApp.currentEvent, event.window === button.window,
              event.type == .leftMouseDown || event.type == .leftMouseUp else { return .menu }
        let point = button.convert(event.locationInWindow, from: nil)
        return point.x > popoverAnchor(for: button).maxX ? .resources : .menu
    }

    private func refreshPopoverLanguage() {
        popoverLayout.language = inputMonitor.selectedLanguage
    }

    private func selectLayout(_ language: LayoutLanguage) {
        if inputMonitor.selectInputLayout(language) {
            popoverLayout.layoutError = nil
            refreshPopoverLanguage()
        } else {
            popoverLayout.layoutError = String(localized: "Enable this input source in macOS Keyboard settings.")
        }
    }

    private func showStatusPopover(_ page: StatusPopoverPage, keyboardOrigin: NSRunningApplication? = nil) {
        guard let button = statusItem?.button, button.window?.isVisible == true else {
            NSSound.beep()
            return
        }
        closeKeyboardPanel(discardSuggestion: true, restoreFocus: false)
        statusPopoverOrigin = keyboardOrigin
        if keyboardOrigin != nil { NSApplication.shared.activate() }
        refreshSeason()
        refreshPopoverLanguage()
        settingsState.access = inputAccess.currentAccess()
        popoverLayout.layoutError = nil
        popoverLayout.page = page
        updateStatusPopoverFrame()
        statusPopover.makeKeyAndOrderFront(nil)
    }

    private func openPopoverSettings() {
        prepareSettings()
        popoverLayout.page = .settings
    }

    private func popoverAnchor(for button: NSStatusBarButton) -> NSRect {
        let bounds = button.bounds
        guard let icon = menuBarIcon, let image = button.image,
              image.size.width > icon.size.width, let cell = button.cell else { return bounds }
        let imageRect = cell.imageRect(forBounds: bounds)
        let anchor = NSRect(x: imageRect.minX, y: bounds.minY, width: icon.size.width, height: bounds.height)
            .intersection(bounds)
        return anchor.isEmpty ? bounds : anchor
    }

    private func updateStatusPopoverFrame() {
        guard let button = statusItem?.button, let window = button.window, let screen = window.screen else {
            closeStatusPopover()
            return
        }
        let anchor = window.convertToScreen(button.convert(popoverAnchor(for: button), to: nil))
        let frame = popoverLayout.frame(below: anchor, on: screen.visibleFrame)
        if statusPopover.frame != frame { statusPopover.setFrame(frame, display: true) }
    }

    private func closeStatusPopover(restoreFocus: Bool = true) {
        let origin = statusPopoverOrigin
        statusPopoverOrigin = nil
        guard statusPopover.isVisible else { return }
        if popoverLayout.page == .settings { settingsState.isRecording = false }
        statusPopover.orderOut(nil)
        if restoreFocus { restoreIfKlavomovaHasFocus(origin) }
    }

    private func handleHotKey() {
        guard !cleaningInput.isActive else { return }
        if cleaningSetupWindow != nil {
            openCleaningSetup()
            return
        }
        if settingsState.isRecording {
            if let shortcut = hotKey.registeredShortcut { registerShortcut(shortcut, saving: true) }
            return
        }
        if statusPopover.isVisible {
            closeStatusPopover()
        } else if keyboardSession != nil {
            closeKeyboardPanel(discardSuggestion: true)
        } else {
            openKeyboardPanel(useStatusItem: false)
        }
    }

    private func undoFromShortcut() {
        guard !cleaningInput.isActive, cleaningSetupWindow == nil, !settingsState.isRecording,
              settingsWindow?.isKeyWindow != true else { return }
        if let session = keyboardSession {
            closeKeyboardPanel(discardSuggestion: true)
            performEditAfterPanel(origin: session.origin) { self.inputMonitor.undoLastCorrection() }
        } else if !inputMonitor.undoLastCorrection() {
            NSSound.beep()
        }
    }

    private func openSettings() {
        let origin = keyboardSession?.origin ?? statusPopoverOrigin ?? NSWorkspace.shared.frontmostApplication
        closeKeyboardPanel(discardSuggestion: true, restoreFocus: false)
        closeStatusPopover(restoreFocus: false)
        if origin?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            settingsOrigin = origin
        }
        prepareSettings()
        let window = settingsWindow ?? makeSettingsWindow()
        NSApplication.shared.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func prepareSettings() {
        settingsState.access = inputAccess.currentAccess()
        settingsState.selected = settingsControls.first ?? .refreshAccess
        settingsState.isRecording = false
        settingsState.message = nil
    }

    private func makeSettingsWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 410, height: 470),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        window.title = String(localized: "Klavomova Settings")
        window.backgroundColor = .windowBackgroundColor
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 375, height: 410)
        window.delegate = self
        window.contentViewController = NSHostingController(
            rootView: SettingsContent(
                state: settingsState, preferences: preferences, exceptions: exceptions, profiles: profiles, seasonal: seasonal
            ) {
                [weak self] in self?.performSetting($0)
            }
        )
        window.center()
        settingsWindow = window
        return window
    }

    private func handleSettingsKey(_ event: NSEvent) -> NSEvent? {
        guard !cleaningInput.isActive else { return nil }
        let inPopover = statusPopover.isVisible && event.window === statusPopover
        if inPopover, popoverLayout.page != .settings {
            guard event.keyCode == kVK_Escape else { return event }
            if popoverLayout.page == .menu { closeStatusPopover() } else { popoverLayout.page = .menu }
            return nil
        }
        let inSettingsWindow = settingsWindow?.isKeyWindow == true && event.window === settingsWindow
        guard inPopover || inSettingsWindow else { return event }
        let key = Int(event.keyCode)
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if settingsState.isRecording {
            guard !event.isARepeat else { return nil }
            if key == kVK_Escape, modifiers.isEmpty {
                settingsState.isRecording = false
                settingsState.message = nil
            } else if let shortcut = MacLayoutHotKey.shortcut(for: event) {
                registerShortcut(shortcut, saving: true)
            } else {
                settingsState.message = String(localized: "Include Control, Option, or Command in the shortcut.")
            }
            return nil
        }
        let controls = settingsControls
        if key == kVK_Tab, modifiers.subtracting(.shift).isEmpty {
            let index = controls.firstIndex(of: settingsState.selected) ?? 0
            let step = modifiers.contains(.shift) ? controls.count - 1 : 1
            settingsState.selected = controls[(index + step) % controls.count]
            return nil
        }
        guard modifiers.isEmpty else { return event }
        switch key {
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
            if !event.isARepeat { performSetting(settingsState.selected) }
            return nil
        case kVK_Escape:
            if inPopover { popoverLayout.page = .menu } else { settingsWindow?.performClose(nil) }
            return nil
        default:
            return event
        }
    }

    private var settingsControls: [LayoutSettingsControl] {
        LayoutSettingsControl.order(access: settingsState.access, exceptions: exceptions.entries, profiles: profiles.entries)
    }

    private func performSetting(_ control: LayoutSettingsControl) {
        settingsState.selected = control
        if control != .recordHotKey { settingsState.isRecording = false }
        switch control {
        case .recordHotKey:
            settingsState.isRecording = true
            settingsState.message = nil
        case .togglePause:
            togglePause()
        case .toggleAutomaticReplacement:
            let enabled = !preferences.isAutomaticReplacementEnabled
            inputMonitor.setAutomaticReplacementEnabled(enabled)
            preferences.setAutomaticReplacementEnabled(enabled)
        case .inputMonitoring:
            inputAccess.request(.inputMonitoring)
            settingsState.access = inputAccess.currentAccess()
        case .accessibility:
            inputAccess.request(.accessibility)
            settingsState.access = inputAccess.currentAccess()
        case .refreshAccess:
            settingsState.access = inputAccess.currentAccess()
        case .addApplicationProfile:
            chooseApplication()
        case .editApplicationProfile(let identifier):
            if let profile = profiles.profile(for: identifier) { editProfile(profile, canRemove: true) }
        case .importExceptions:
            chooseTerms()
        case .removeException(let exception):
            let index = settingsControls.firstIndex(of: control) ?? 0
            exceptions.remove(exception)
            let remaining = settingsControls
            settingsState.selected = remaining[min(index, remaining.count - 1)]
        }
        if !settingsControls.contains(settingsState.selected) { settingsState.selected = .refreshAccess }
    }

    private func settingsSheetWindow() -> NSWindow? {
        if statusPopover.isVisible || settingsWindow?.isKeyWindow != true { openSettings() }
        guard let settingsWindow, settingsWindow.attachedSheet == nil else { return nil }
        return settingsWindow
    }

    private func chooseApplication() {
        guard let window = settingsSheetWindow() else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose an Application")
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.beginSheetModal(for: window) { [weak self, panel] response in
            guard response == .OK, let self, let url = panel.url else { return }
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier else {
                self.showSettingsError(String(localized: "Choose another application with a bundle identifier."))
                return
            }
            let existing = self.profiles.profile(for: id)
            let name = FileManager.default.displayName(atPath: url.path)
            let profile = existing ?? LayoutApplicationProfile(bundleIdentifier: id, name: name, mode: .automatic)
            DispatchQueue.main.async {
                self.editProfile(profile, canRemove: existing != nil)
            }
        }
    }

    private func editProfile(_ profile: LayoutApplicationProfile, canRemove: Bool) {
        guard let window = settingsSheetWindow() else { return }
        let modes = LayoutCorrectionMode.allCases
        let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26))
        menu.addItems(withTitles: modes.map { mode in
            switch mode {
            case .automatic: String(localized: "Automatic")
            case .suggestionsOnly: String(localized: "Suggestions Only")
            case .disabled: String(localized: "Off")
            }
        })
        menu.selectItem(at: modes.firstIndex(of: profile.mode) ?? 0)
        menu.setAccessibilityLabel(String(localized: "Correction mode"))
        let alert = NSAlert()
        alert.messageText = String(localized: "Correction for \(profile.name)")
        alert.informativeText = String(localized: "Choose how Klavomova corrects the keyboard layout in this application.")
        alert.accessoryView = menu
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if canRemove { alert.addButton(withTitle: String(localized: "Remove Profile")) }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                guard modes.indices.contains(menu.indexOfSelectedItem) else { return }
                self.profiles.save(LayoutApplicationProfile(
                    bundleIdentifier: profile.id, name: profile.name, mode: modes[menu.indexOfSelectedItem]
                ))
                self.settingsState.selected = .editApplicationProfile(profile.id)
            case .alertThirdButtonReturn:
                guard canRemove else { return }
                self.profiles.remove(profile.id)
                self.settingsState.selected = .addApplicationProfile
            default: return
            }
            self.inputMonitor.invalidateCorrectionContext()
        }
    }

    private func chooseTerms() {
        guard let window = settingsSheetWindow() else { return }
        settingsState.selected = .importExceptions
        let panel = NSOpenPanel()
        panel.title = String(localized: "Import Technical Terms")
        panel.message = String(localized: "Choose a UTF-8 text file with one term per line.")
        panel.allowedContentTypes = [.plainText]
        let language = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26))
        language.addItems(withTitles: [String(localized: "English"), String(localized: "Ukrainian")])
        language.selectItem(at: inputMonitor.selectedLanguage == .ukrainian ? 1 : 0)
        language.setAccessibilityLabel(String(localized: "Language of Imported Terms"))
        panel.accessoryView = language
        panel.isAccessoryViewDisclosed = true
        panel.beginSheetModal(for: window) { [weak self, panel] response in
            guard response == .OK, let self, let url = panel.url else { return }
            let selected: LayoutLanguage = language.indexOfSelectedItem == 1 ? .ukrainian : .english
            self.importTerms(from: url, language: selected)
        }
    }

    private func importTerms(from url: URL, language: LayoutLanguage) {
        settingsState.importMessage = nil
        Task { [weak self] in
            do {
                let entries = try await Task.detached(priority: .userInitiated) {
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    let limit = LayoutExceptionImport.maximumBytes + 1
                    var data = Data()
                    while data.count < limit,
                          let chunk = try file.read(upToCount: limit - data.count), !chunk.isEmpty {
                        data.append(chunk)
                    }
                    return try LayoutExceptionImport.parse(data, language: language)
                }.value
                guard let self else { return }
                let added = self.exceptions.importEntries(entries)
                if added > 0 { self.inputMonitor.invalidateCorrectionContext() }
                self.settingsState.importMessage = added == 0
                    ? String(localized: "No new terms to import.")
                    : String(localized: "Imported \(added) terms.")
            } catch {
                self?.settingsState.importMessage = switch error {
                case LayoutExceptionImportError.invalidUTF8:
                    String(localized: "The file must use UTF-8 encoding.")
                case LayoutExceptionImportError.tooLarge:
                    String(localized: "The file is larger than 1 MiB.")
                case LayoutExceptionImportError.invalidLine(let line):
                    String(localized: "Line \(line) must contain one term without spaces.")
                default:
                    String(localized: "Could not read the terms file.")
                }
            }
        }
    }

    private func showSettingsError(_ message: String) {
        guard let window = settingsSheetWindow() else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.beginSheetModal(for: window)
    }

    private func registerShortcut(_ shortcut: LayoutHotKey, saving: Bool) {
        do {
            try hotKey.register(shortcut)
            if saving { preferences.saveRegisteredHotKey(shortcut) }
            settingsState.isRecording = false
            settingsState.message = nil
            updateShortcutTitle()
        } catch {
            settingsState.message = hotKey.registeredShortcut == nil
                ? String(localized: "The shortcut is unavailable. Choose another combination.")
                : String(localized: "The shortcut is unavailable. The previous shortcut is still active.")
        }
    }

    private func updateShortcutTitle() {
        settingsState.shortcut = MacLayoutHotKey.title(for: preferences.hotKey)
    }

    private func togglePause() {
        preferences.setPaused(!preferences.isPaused)
        inputMonitor.setPaused(preferences.isPaused)
        updateStatusButton()
    }

    private func updateSuggestion(_ value: MacLayoutSuggestion?) {
        guard suggestion?.id != value?.id else { return }
        suggestion = value
        updateStatusButton()
        if let session = keyboardSession {
            if let id = session.suggestion?.id, id != value?.id {
                closeKeyboardPanel(discardSuggestion: false)
            }
        } else {
            suggestionPanel.orderOut(nil)
            if let value { showPassiveSuggestion(value) }
        }
    }

    private func updateStatusButton() {
        let label = if preferences.isPaused {
            String(localized: "Klavomova, correction paused")
        } else if suggestion != nil {
            String(localized: "Klavomova, correction available")
        } else {
            String(localized: "Klavomova")
        }
        guard let button = statusItem?.button else { return }
        let metrics = ResourceIndicator.allCases.filter { resources.enabled.contains($0) }.map { indicator in
            let value = indicator.fraction(in: resources.latest)?.formatted(.percent.precision(.fractionLength(0)))
                ?? String(localized: "Unavailable")
            return "\(indicator.name) \(value)"
        }
        let description = ([label] + metrics).joined(separator: ", ")
        let image = ResourceStatusImage.make(
            enabled: resources.enabled, sample: resources.latest, appearance: button.effectiveAppearance,
            leadingIcon: menuBarIcon
        ) ?? menuBarIcon ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: label)
        button.image = image
        button.title = image == nil ? "ї" : ""
        button.toolTip = description
        button.setAccessibilityLabel(description)
        if statusPopover.isVisible { updateStatusPopoverFrame() }
    }

    private func showPassiveSuggestion(_ value: MacLayoutSuggestion) {
        let size = CGSize(width: 218, height: 44)
        guard let frame = suggestionFrame(for: value, size: size) else { return }
        suggestionPanel.present(
            LayoutSuggestionView(
                candidate: value.candidate,
                shortcutTitle: hotKey.registeredShortcut == nil ? nil : settingsState.shortcut,
                openActions: { [weak self] in self?.openKeyboardPanel(useStatusItem: false) }
            ),
            frame: frame
        )
    }

    private func openKeyboardPanel(useStatusItem: Bool) {
        guard keyboardSession == nil else { return }
        let value = suggestion
        let selection = inputMonitor.captureSelection()
        let menu = LayoutKeyboardMenu(
            hasSuggestion: value != nil, canCorrectSelection: selection != nil,
            hasLastCorrection: inputMonitor.hasLastCorrection
        )
        let size = CGSize(width: 268, height: 139 + 29 * CGFloat(menu.actions.count - 3))
        let nearWord = useStatusItem ? nil : value.flatMap { suggestionFrame(for: $0, size: size) }
        guard let frame = nearWord ?? statusPanelFrame(size: size) else { return }
        let origin = statusPopoverOrigin ?? NSWorkspace.shared.frontmostApplication
        closeStatusPopover(restoreFocus: false)
        keyboardSession = KeyboardSession(
            origin: origin, suggestion: value, selection: selection, menu: menu
        )
        guard let content = keyboardMenuView() else { return }
        suggestionPanel.present(content, frame: frame, keyHandler: { [weak self] in self?.handlePanelKey($0) == true })
    }

    private func keyboardMenuView() -> KeyboardMenuContent? {
        guard let session = keyboardSession else { return nil }
        return KeyboardMenuContent(
            seasonal: seasonal,
            content: LayoutKeyboardMenuView(
                menu: session.menu, candidate: session.suggestion?.candidate, isPaused: preferences.isPaused
            ) { [weak self] in self?.performKeyboardAction($0) }
        )
    }

    private func handlePanelKey(_ event: NSEvent) -> Bool {
        guard var session = keyboardSession,
              let command = MacLayoutPanelKey(
                  keyCode: event.keyCode, modifiers: event.modifierFlags, isRepeat: event.isARepeat
              ) else { return false }
        switch command {
        case .move(let backward):
            session.menu.move(backward: backward)
        case .activate:
            performKeyboardAction(session.menu.selected)
            return true
        case .dismiss:
            closeKeyboardPanel(discardSuggestion: true)
            return true
        case .ignoreRepeat:
            return true
        }
        keyboardSession = session
        if let view = keyboardMenuView() { suggestionPanel.updateKeyboardContent(view) }
        return true
    }

    private func performKeyboardAction(_ action: LayoutKeyboardAction) {
        guard let session = keyboardSession, session.menu.actions.contains(action) else { return }
        if let value = session.suggestion, let response = action.suggestionAction {
            guard suggestion?.id == value.id else { return }
            closeKeyboardPanel(discardSuggestion: false)
            updateSuggestion(nil)
            inputMonitor.resolveSuggestion(value.id, action: response, returningFocus: true)
            return
        }
        switch action {
        case .switchLayout:
            closeKeyboardPanel(discardSuggestion: false)
            if !inputMonitor.switchInputLayout() { NSSound.beep() }
        case .correctSelection:
            guard let selection = session.selection else { return }
            closeKeyboardPanel(discardSuggestion: true)
            performEditAfterPanel(origin: session.origin) { self.inputMonitor.correctSelection(selection) }
        case .undoCorrection:
            closeKeyboardPanel(discardSuggestion: true)
            performEditAfterPanel(origin: session.origin) { self.inputMonitor.undoLastCorrection() }
        case .cleaning:
            openCleaningSetup()
        case .resources:
            showStatusPopover(.resources, keyboardOrigin: session.origin)
        case .togglePause:
            closeKeyboardPanel(discardSuggestion: true)
            togglePause()
        case .settings:
            openSettings()
        case .replace, .keep, .remember:
            break
        }
    }

    private func performEditAfterPanel(origin: NSRunningApplication?, edit: @escaping @MainActor () -> Bool) {
        guard let origin, !origin.isTerminated else { return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        Task { @MainActor in
            for _ in 0..<5 {
                guard !cleaningInput.isActive else { return }
                let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
                if frontmost == origin.processIdentifier {
                    if !edit() { NSSound.beep() }
                    return
                }
                guard frontmost == ownPID, origin.processIdentifier != ownPID else { return }
                try? await Task.sleep(for: .milliseconds(15))
            }
            NSSound.beep()
        }
    }

    private func closeKeyboardPanel(discardSuggestion: Bool, restoreFocus: Bool = true) {
        guard let session = keyboardSession else { return }
        keyboardSession = nil
        suggestionPanel.dismiss()
        if restoreFocus { restoreIfKlavomovaHasFocus(session.origin) }
        if discardSuggestion, let id = session.suggestion?.id, suggestion?.id == id {
            updateSuggestion(nil)
            inputMonitor.resolveSuggestion(id, action: .keep)
        }
    }

    private func restoreIfKlavomovaHasFocus(_ origin: NSRunningApplication?) {
        guard let origin, !origin.isTerminated,
              origin.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier else {
            return
        }
        expectedFocusReturn = (origin.processIdentifier, ContinuousClock.now.advanced(by: .milliseconds(150)))
        if !origin.activate(options: []) { expectedFocusReturn = nil }
    }

    private func isExpectedPanelActivation(_ pid: pid_t) -> Bool {
        if keyboardSession != nil, pid == ProcessInfo.processInfo.processIdentifier { return true }
        guard let restoration = expectedFocusReturn, pid == restoration.pid,
              ContinuousClock.now < restoration.deadline else { return false }
        expectedFocusReturn = nil
        return true
    }

    private func frontmostApplicationChanged() {
        guard let session = keyboardSession, let running = NSWorkspace.shared.frontmostApplication,
              running.processIdentifier != session.origin?.processIdentifier,
              running.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        closeKeyboardPanel(discardSuggestion: true, restoreFocus: false)
    }

    private func suggestionFrame(for value: MacLayoutSuggestion, size: CGSize) -> CGRect? {
        guard let top = NSScreen.screens.first?.frame.maxY else { return nil }
        return [value.wordBounds, value.caretBounds].compactMap { $0 }.lazy.compactMap { bounds in
            let anchor = MacSuggestionPlacement.appKitRect(bounds, primaryScreenTop: top)
            return self.placement(anchor: anchor, size: size, preferBelow: false)
        }.first
    }

    private func statusPanelFrame(size: CGSize) -> CGRect? {
        if let anchor = statusButtonFrame,
           let frame = placement(anchor: anchor, size: size, preferBelow: true) { return frame }
        guard let screen = NSScreen.main, screen.visibleFrame.width >= size.width,
              screen.visibleFrame.height >= size.height else { return nil }
        return CGRect(
            x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height,
            width: size.width, height: size.height
        )
    }

    private func placement(anchor: CGRect, size: CGSize, preferBelow: Bool) -> CGRect? {
        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) else { return nil }
        return MacSuggestionPlacement.frame(
            anchor: anchor, size: size, visibleFrame: screen.visibleFrame, preferBelow: preferBelow
        )
    }

    private var statusButtonFrame: CGRect? {
        guard let button = statusItem?.button, let window = button.window, window.isVisible else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func suggestionOwnsClick(_ quartzPoint: CGPoint) -> Bool {
        guard suggestion != nil, let top = NSScreen.screens.first?.frame.maxY else { return false }
        let point = CGPoint(x: quartzPoint.x, y: top - quartzPoint.y)
        return (suggestionPanel.isVisible && suggestionPanel.frame.contains(point))
            || statusButtonFrame?.contains(point) == true
    }
}

private enum StatusPopoverPage: Hashable {
    case menu, resources, settings
}

@Observable @MainActor
private final class StatusPopoverLayout {
    var page = StatusPopoverPage.menu
    var language: LayoutLanguage?
    var layoutError: String?
    var contentHeight: CGFloat = 350

    func frame(below anchor: NSRect, on visibleFrame: NSRect) -> NSRect {
        let available = visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(396, floor(available.width))
        let top = min(available.maxY, anchor.minY - 4)
        let height = min(600, max(1, top - available.minY), contentHeight)
        let x = max(available.minX, min(available.maxX - width, round(anchor.midX - width / 2)))
        return NSRect(x: x, y: top - height, width: width, height: height)
    }
}

@MainActor
private final class StatusPopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
    }
}

private struct ResourcePopoverContent: View {
    let monitor: MacResourceMonitor
    let seasonal: MacSeasonalPreferences
    let layout: StatusPopoverLayout
    let settings: SettingsNavigation
    let preferences: MacLayoutKeyboardPreferences
    let exceptions: MacLayoutExceptions
    let profiles: MacLayoutApplicationProfiles
    let resizePopover: () -> Void
    let selectLanguage: (LayoutLanguage) -> Void
    let performSetting: (LayoutSettingsControl) -> Void
    let showActions: () -> Void
    let showCleaning: () -> Void
    let showSettings: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                        guard height > 0, height != layout.contentHeight else { return }
                        layout.contentHeight = height
                        resizePopover()
                    }
            }
            .id(layout.page)
            .defaultScrollAnchor(.top)
            .onChange(of: settings.selected) { _, control in
                if layout.page == .settings { proxy.scrollTo(control) }
            }
        }
        .background(.regularMaterial)
        .seasonalDecoration(seasonal.visibleEffects)
        .clipShape(.rect(cornerRadius: 19))
    }

    private var content: some View {
        GlassEffectContainer(spacing: 6) {
            VStack(alignment: .leading, spacing: 14) {
                if layout.page != .menu {
                    Button("Back to Menu", systemImage: "chevron.left") {
                        settings.isRecording = false
                        layout.page = .menu
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }

                switch layout.page {
                case .menu:
                    menu
                case .resources:
                    ResourceDashboardView(
                        enabled: monitor.enabled, sample: monitor.latest, pressure: monitor.pressure,
                        diskRates: monitor.diskRates, history: monitor.history, timestamp: monitor.timestamp,
                        setEnabled: { monitor.setEnabled($0, for: $1) }
                    )
                case .settings:
                    LayoutKeyboardSettingsView(
                        access: settings.access, exceptions: exceptions.entries, shortcut: settings.shortcut,
                        isRecording: settings.isRecording, isPaused: preferences.isPaused,
                        isAutomaticReplacementEnabled: preferences.isAutomaticReplacementEnabled,
                        selected: settings.selected, message: settings.message,
                        profiles: profiles.entries, importMessage: settings.importMessage, scrolls: false, perform: performSetting
                    )
                }
            }
            .padding(16)
        }
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                Text(verbatim: "ї")
                    .font(.title.weight(.bold))
                    .frame(width: 42, height: 42)
                    .glassEffect(.regular.tint(.purple.opacity(0.28)), in: .rect(cornerRadius: 13))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Klavomova")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Keyboard layout").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if let language = layout.language {
                    badge(language, active: true)
                        .accessibilityLabel(language == .english ? Text("English active") : Text("Ukrainian active"))
                }
            }
            Divider()
            if settings.access.isReady {
                Text("Active layout").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                languageButton(.english, name: "English")
                languageButton(.ukrainian, name: "Українська")
                if let error = layout.layoutError {
                    Text(verbatim: error).font(.callout).foregroundStyle(.secondary)
                }
                Label {
                    Text("Permissions granted")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                .font(.callout)
            } else {
                permissionSummary
            }
            if seasonal.isInSeason {
                SeasonalEffectToggles(enabled: seasonal.visibleEffects, setEnabled: seasonal.setEnabled)
                    .glassEffect(in: .rect(cornerRadius: 13))
            }
            Divider()
            Button(action: showSettings) {
                HStack {
                    Text(settings.access.isReady ? "Settings" : "Set Up Access")
                        .fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 37)
                .contentShape(.rect)
                .glassEffect(.regular.tint(.purple.opacity(settings.access.isReady ? 0.12 : 0.35)).interactive(),
                             in: .rect(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    primaryMenuButtons
                    resourceMenuButton
                    Spacer(minLength: 0)
                    quitMenuButton
                }
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        primaryMenuButtons
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 6) {
                        resourceMenuButton
                        Spacer(minLength: 0)
                        quitMenuButton
                    }
                }
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    @ViewBuilder private var primaryMenuButtons: some View {
        Button("Actions", action: showActions).fixedSize()
        Button("Clean Keyboard…", action: showCleaning).fixedSize()
    }

    private var resourceMenuButton: some View {
        Button("Mac Resources") { layout.page = .resources }.fixedSize()
    }

    private var quitMenuButton: some View {
        Button("Quit") { NSApplication.shared.terminate(nil) }
            .accessibilityLabel("Quit Klavomova")
            .fixedSize()
    }

    private func languageButton(_ language: LayoutLanguage, name: LocalizedStringKey) -> some View {
        let active = layout.language == language
        return Button {
            selectLanguage(language)
        } label: {
            HStack(spacing: 10) {
                badge(language, active: active).accessibilityHidden(true)
                Text(name).fontWeight(.semibold)
                Spacer()
                if active { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .padding(9)
            .contentShape(.rect)
            .glassEffect(.regular.tint(active ? .purple.opacity(0.25) : nil).interactive(), in: .rect(cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func badge(_ language: LayoutLanguage, active: Bool) -> some View {
        Text(verbatim: language == .english ? "EN" : "УК")
            .font(.caption.weight(.bold))
            .padding(.horizontal, 7)
            .frame(minWidth: 34, minHeight: 27)
            .background(.primary.opacity(active ? 0.13 : 0.07), in: .rect(cornerRadius: 7))
    }

    private var permissionSummary: some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Access required", systemImage: "exclamationmark.circle")
                    .font(.headline)
                Text("Allow Klavomova to read keyboard input and interact with other apps.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .glassEffect(.regular.tint(.orange.opacity(0.17)), in: .rect(cornerRadius: 13))
            Text("Permissions").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            accessStatus("Input Monitoring", granted: settings.access.canMonitorInput)
            accessStatus("Accessibility", granted: settings.access.canUseAccessibility)
        }
    }

    private func accessStatus(_ title: LocalizedStringKey, granted: Bool) -> some View {
        HStack {
            Text(title).fontWeight(.medium)
            Spacer()
            Text(granted ? "Granted" : "Required").foregroundStyle(.secondary)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

private struct SeasonalEffectToggles: View {
    let enabled: Set<SeasonalEffect>
    let setEnabled: (Bool, SeasonalEffect) -> Void

    var body: some View {
        HStack {
            toggle("Garland", effect: .garland)
            Spacer(minLength: 12)
            toggle("Snow", effect: .snow)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func toggle(_ title: LocalizedStringKey, effect: SeasonalEffect) -> some View {
        Toggle(isOn: Binding(
            get: { enabled.contains(effect) },
            set: { setEnabled($0, effect) }
        )) {
            Text(title)
        }
        .accessibilityLabel(Text(title))
    }
}

private struct KeyboardSession {
    let origin: NSRunningApplication?
    let suggestion: MacLayoutSuggestion?
    let selection: MacLayoutSelection?
    var menu: LayoutKeyboardMenu
}

@Observable @MainActor
private final class CleaningSetupState {
    var duration: CleaningDuration = .standard
    var isStarting = false
    var message: String?
}

private struct CleaningSetupContent: View {
    @Bindable var state: CleaningSetupState
    let seasonal: MacSeasonalPreferences
    let start: () -> Void
    let cancel: () -> Void

    var body: some View {
        CleaningSetupView(
            selection: $state.duration, message: state.message, isStarting: state.isStarting,
            start: start, cancel: cancel
        )
        .seasonalDecoration(seasonal.visibleEffects)
    }
}

@Observable @MainActor
private final class SettingsNavigation {
    var access = InputAccess(canMonitorInput: false, canUseAccessibility: false)
    var shortcut = ""
    var selected: LayoutSettingsControl = .recordHotKey
    var isRecording = false
    var message: String?
    var importMessage: String?
}

private struct SettingsContent: View {
    let state: SettingsNavigation
    let preferences: MacLayoutKeyboardPreferences
    let exceptions: MacLayoutExceptions
    let profiles: MacLayoutApplicationProfiles
    let seasonal: MacSeasonalPreferences
    let perform: (LayoutSettingsControl) -> Void

    var body: some View {
        LayoutKeyboardSettingsView(
            access: state.access, exceptions: exceptions.entries, shortcut: state.shortcut,
            isRecording: state.isRecording, isPaused: preferences.isPaused,
            isAutomaticReplacementEnabled: preferences.isAutomaticReplacementEnabled,
            selected: state.selected, message: state.message,
            profiles: profiles.entries, importMessage: state.importMessage, perform: perform
        )
        .background {
            SettingsBackdrop()
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
        .seasonalDecoration(seasonal.visibleEffects)
    }
}

private struct SettingsBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct KeyboardMenuContent: View {
    let seasonal: MacSeasonalPreferences
    let content: LayoutKeyboardMenuView

    var body: some View {
        content.seasonalDecoration(seasonal.visibleEffects)
    }
}

private final class SuggestionPanel: NSPanel {
    private var keyHandler: ((NSEvent) -> Bool)?
    private var keyboardContent: ClickThroughHostingView<KeyboardMenuContent>?
    override var canBecomeKey: Bool { keyHandler != nil }
    var isHandlingKeys: Bool { keyHandler != nil && isKeyWindow }

    init() {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
    }

    func present(_ content: LayoutSuggestionView, frame: CGRect) {
        keyHandler = nil
        keyboardContent = nil
        contentView = ClickThroughHostingView(rootView: content)
        setFrame(frame, display: true)
        orderFrontRegardless()
    }

    func present(_ content: KeyboardMenuContent, frame: CGRect, keyHandler: @escaping (NSEvent) -> Bool) {
        self.keyHandler = keyHandler
        let hosting = ClickThroughHostingView(rootView: content)
        keyboardContent = hosting
        contentView = hosting
        setFrame(frame, display: true)
        makeKeyAndOrderFront(nil)
    }

    func updateKeyboardContent(_ content: KeyboardMenuContent) {
        keyboardContent?.rootView = content
    }

    func dismiss() {
        orderOut(nil)
        keyHandler = nil
        keyboardContent = nil
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }
}

private final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
