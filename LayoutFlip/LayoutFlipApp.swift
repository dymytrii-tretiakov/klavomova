import AppKit
import Carbon
import KeySwitchCore
import KeySwitchPlatform
import KeySwitchUI
import Observation
import SwiftUI
import UniformTypeIdentifiers

@main
enum LayoutFlipApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = LayoutFlipAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class LayoutFlipAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let inputAccess = MacInputAccess()
    private let exceptions = MacLayoutExceptions()
    private let profiles = MacLayoutApplicationProfiles()
    private let preferences = MacLayoutKeyboardPreferences()
    private let seasonal = MacSeasonalPreferences(
        allowsPreview: LayoutFlipAppDelegate.allowsSeasonPreview, now: LayoutFlipAppDelegate.seasonalDate
    )
    private var sourceObserver: NSObjectProtocol?
    private var seasonObservers: [NSObjectProtocol] = []
    /// The garland under the menu bar and the snow over the desktop, behind every window. It leaves its own
    /// panels out of the window list it reads.
    private lazy var seasonalOverlay = SeasonalDesktopOverlay(
        windows: { MacWindowFrames.visible().map { SeasonalDesktopWindow(id: $0.number, frame: $0.frame) } },
        dock: { MacDockFrame.current() }
    )
    private let settingsState = SettingsNavigation()
    private let suggestionPanel = SuggestionPanel()
    private let statusPopover = StatusPopoverPanel()
    private let popoverLayout = StatusPopoverLayout()
    private var statusItem: NSStatusItem?
    private var statusPopoverOrigin: NSRunningApplication?
    /// Where the open panel hangs from. Kept while it is open so a changing status item width cannot move it.
    private var statusPopoverAnchor: NSRect?
    private lazy var resources = MacResourceMonitor { [weak self] in self?.updateStatusButton() }
    private lazy var menuBarIcons = Self.menuBarIcons(named: "MenuBarIcon")
    /// The same four states under a snow cap. Both sets ship in the bundle, so the calendar alone swaps them.
    private lazy var seasonalMenuBarIcons = Self.menuBarIcons(named: "MenuBarIconSeasonal")
    private static func menuBarIcons(named prefix: String) -> [StatusIcon: NSImage] {
        let names: [StatusIcon: String] = [
            .idle: prefix, .suggestion: prefix + "Suggestion",
            .paused: prefix + "Paused", .accessRequired: prefix + "Access",
        ]
        return names.compactMapValues { name in
            guard let url = Bundle.main.url(forResource: name, withExtension: "svg"),
                  let image = NSImage(contentsOf: url) else { return nil }
            image.isTemplate = true
            image.size = NSSize(width: 16, height: 16)
            return image
        }
    }
    private var statusIcon: StatusIcon {
        StatusIcon(
            access: inputAccess.currentAccess(), isPaused: preferences.isPaused, hasSuggestion: suggestion != nil
        )
    }
    private var menuBarIcon: NSImage? { menuBarIcon(for: statusIcon) }
    private func menuBarIcon(for state: StatusIcon) -> NSImage? {
        let dressed = seasonal.isAvailable ? seasonalMenuBarIcons[state] : nil
        return dressed ?? menuBarIcons[state] ?? menuBarIcons[.idle]
    }
    private var accessPoll: Timer?
    private var settingsWindow: NSWindow?
    private var settingsOrigin: NSRunningApplication?
    private var keyMonitor: Any?
    private var isReviewing = false
    private var mouseMonitor: Any?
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
    // Created at launch: a click on a notification can only reach a delegate that already exists.
    private let notifications = MacUserNotifications()
    private var isAnnouncingSeason = false
    private var seasonIntroPanel: NSPanel?
    /// The season the open introduction answers for; `nil` while it is only a rehearsal.
    private var seasonIntroSeason: Int?
    private lazy var cleaningInput = MacCleaningInputFilter(
        onProgress: { [weak self] in self?.cleaningScreen?.progress = $0 },
        onEnd: { [weak self] in self?.finishCleaning($0) }
    )
    private lazy var hotKey = MacLayoutHotKey(
        onPress: { [weak self] in self?.handleHotKey() },
        onDoubleShift: { [weak self] in self?.handleDoubleShift() }
    )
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

    /// Debug builds can show the seasonal effects on any date, so they can be tested without waiting for winter.
    private nonisolated static var allowsSeasonPreview: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    private nonisolated static func seasonalDate() -> Date {
        #if DEBUG
        if let preview = UserDefaults.standard.string(forKey: "LayoutFlipSeasonPreview") {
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
        let wasAvailable = seasonal.isAvailable
        seasonal.refreshSeason()
        BrandMark.shared.setSeasonal(seasonal.isAvailable)
        if seasonal.isAvailable != wasAvailable { updateStatusButton() }
        refreshMenu()
        seasonalOverlay.update(effects: seasonal.visibleEffects)
        announceSeason()
        if seasonal.isAvailable {
            presentSeasonIntro()
        } else {
            closeSeasonIntro(acknowledged: false)
        }
    }

    /// Shows the card that introduces the seasonal effects under the menu bar icon. The switches exist for four
    /// weeks a year inside a menu, so without it the feature would pass unnoticed. The card takes no focus, does
    /// not close on outside clicks and comes back on the next launch until the user answers it.
    private func presentSeasonIntro(rehearsal: Bool = false) {
        let season = seasonal.seasonToIntroduce
        guard seasonIntroPanel == nil, rehearsal || season != nil,
              let screen = statusItem?.button?.window?.screen ?? NSScreen.main else { return }
        let host = NSHostingView(rootView: SeasonIntroContent(
            seasonal: seasonal,
            toggle: { [weak self] in self?.performMenuItem(.seasonal($0)) },
            close: { [weak self] in self?.closeSeasonIntro(acknowledged: true) }
        ))
        let panel = StatusPopoverPanel()
        // Below the menu bar panel, so opening the menu is never blocked by the card.
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = host
        let size = host.fittingSize
        let visible = screen.visibleFrame.insetBy(dx: 8, dy: 6)
        let middle = statusButtonFrame?.midX ?? visible.maxX
        let x = max(visible.minX, min(visible.maxX - size.width, round(middle - size.width / 2)))
        panel.setFrame(NSRect(x: x, y: visible.maxY - size.height, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        seasonIntroPanel = panel
        seasonIntroSeason = rehearsal ? nil : season
    }

    private func closeSeasonIntro(acknowledged: Bool) {
        guard let panel = seasonIntroPanel else { return }
        panel.orderOut(nil)
        seasonIntroPanel = nil
        if acknowledged, let season = seasonIntroSeason { seasonal.markIntroduced(season: season) }
        seasonIntroSeason = nil
    }

    /// Once per season, tells the user that the garland and the snow can be turned on.
    /// `rehearsal` posts the same notification for a preview without using up the real one.
    private func announceSeason(rehearsal: Bool = false) {
        let season = seasonal.seasonToAnnounce
        guard !isAnnouncingSeason, rehearsal || season != nil else { return }
        isAnnouncingSeason = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let posted = await notifications.postSeasonalEffectsAvailable()
            // A refusal is not remembered, so the news still arrives if notifications are allowed later.
            if posted, !rehearsal, let season { seasonal.markAnnounced(season: season) }
            isAnnouncingSeason = false
        }
    }

    private func refreshMenu() {
        popoverLayout.menu = StatusMenu(
            access: settingsState.access, seasonalEffects: seasonal.isAvailable, seasonPreview: seasonal.canPreview
        ).keepingSelection(of: popoverLayout.menu)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        item.button?.target = self
        item.button?.action = #selector(openStatusItem)
        updateStatusButton()
        suggestionPanel.delegate = self
        statusPopover.delegate = self
        let popoverController = NSHostingController(rootView: StatusPopoverContent(
            monitor: resources, seasonal: seasonal, layout: popoverLayout,
            settings: settingsState, preferences: preferences,
            resizePopover: { [weak self] in self?.updateStatusPopoverFrame(animated: true) },
            perform: { [weak self] in self?.performMenuItem($0) },
            hover: { [weak self] item, inside in self?.hoverMenuItem(item, inside: inside) },
            back: { [weak self] in self?.navigatePopover(to: .menu) }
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
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            // The pointer took over, so the keyboard cursor in Settings steps back.
            if let self, event.window === self.settingsWindow { self.settingsState.showsCursor = false }
            return event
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
        notifications.onOpenSeasonalEffects = { [weak self] in
            guard let self else { return }
            // The notification leads to the card while it is still unanswered, and to the switches after that.
            if seasonIntroPanel == nil, seasonal.seasonToIntroduce == nil {
                showStatusPopover(.menu)
            } else {
                presentSeasonIntro()
            }
        }
        BrandMark.shared.setSeasonal(seasonal.isAvailable)
        seasonalOverlay.update(effects: seasonal.visibleEffects)
        announceSeason()
        Task { @MainActor [weak self] in
            // The status item has no place on screen yet during launch, and the card hangs from it.
            try? await Task.sleep(for: .seconds(1.5))
            self?.presentSeasonIntro()
        }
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
        if let surface = UserDefaults.standard.string(forKey: "LayoutFlipShow") {
            // Design review: `-LayoutFlipShow menu|resources|settings|actions|suggestion|cleaning` opens one surface
            // and keeps it open, with a Dock icon so the windows are easy to find.
            isReviewing = true
            NSApplication.shared.setActivationPolicy(.regular)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.showForReview(surface)
            }
        }
        #endif
    }

    #if DEBUG
    private func showForReview(_ surface: String) {
        switch surface {
        case "menu": showStatusPopover(.menu)
        case "resources": showStatusPopover(.resources)
        case "settings": openSettings()
        case "actions": openKeyboardPanel(useStatusItem: true)
        case "cleaning": openCleaningSetup()
        case "suggestion":
            guard let screen = NSScreen.main else { return }
            let content = ClickThroughHostingView(rootView: LayoutSuggestionView(
                candidate: LayoutCandidate(typed: "ghbdsn", alternate: "привіт"),
                shortcutTitle: hotKey.registeredShortcut == nil ? nil : settingsState.shortcut, openActions: {}
            ))
            let size = content.fittingSize
            suggestionPanel.present(content, frame: CGRect(
                x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY,
                width: size.width, height: size.height
            ))
        default: NSLog("Unknown review surface: %@", surface)
        }
    }
    #endif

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
            state: cleaningSetup, start: { [weak self] in self?.beginCleaningFromSetup() },
            cancel: { [weak self] in self?.cleaningSetupWindow?.close() }
        ))
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.isReleasedWhenClosed = false
        window.title = String(localized: "Keyboard Cleaning")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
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
        // The ink pours out of the Start button when the dialog started it, otherwise out of the menu bar icon.
        let start = cleaningSetupWindow.map { CGPoint(x: $0.frame.minX + $0.frame.width * 0.73, y: $0.frame.minY + 42) }
        cleaningSetupWindow?.close()

        let model = CleaningScreenModel(deadline: deadline, duration: duration)
        cleaningScreen = model
        let source = statusButtonFrame.map { CGPoint(x: $0.midX, y: $0.midY) }
        cleaningWindows = screens.map { screen in
            let window = NSPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            // The cover paints its own black so it can pour in from the menu bar icon.
            window.backgroundColor = .clear
            window.isOpaque = false
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.hasShadow = false
            window.hidesOnDeactivate = false
            window.ignoresMouseEvents = true
            func unitPoint(_ point: CGPoint?) -> UnitPoint? {
                guard let point, screen.frame.contains(point) else { return nil }
                return UnitPoint(
                    x: (point.x - screen.frame.minX) / screen.frame.width,
                    y: (screen.frame.maxY - point.y) / screen.frame.height
                )
            }
            let home = unitPoint(source) ?? UnitPoint(x: 0.5, y: 0)
            window.contentView = NSHostingView(
                rootView: CleaningScreen(model: model, origin: unitPoint(start) ?? home, home: home)
            )
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
    }

    private func finishCleaning(_ reason: MacCleaningInputEnd) {
        let windows = cleaningWindows
        cleaningWindows.removeAll()
        let ending: CleaningScreenModel.Ending = reason == .unlocked ? .unlocked : .dismissed
        cleaningScreen?.ending = ending
        cleaningScreen = nil
        // Input is live again already; the covers ignore the pointer while they open up.
        Task { @MainActor in
            try? await Task.sleep(for: CleaningScreenModel.closingTime(for: ending))
            windows.forEach { $0.orderOut(nil) }
        }
        inputMonitor.setPaused(preferences.isPaused)
        let notify = notifyCleaningCompletion
        notifyCleaningCompletion = false
        if notify, reason == .expired || reason == .unlocked {
            Task { @MainActor [weak self] in await self?.notifications.postCleaningCompletion(for: reason) }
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
        if statusPopover.isVisible {
            statusPopoverAnchor = nil
            updateStatusPopoverFrame()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refreshAccess()
        refreshSeason()
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleaningInput.stop()
        resources.stop()
        hotKey.stop()
        undoHotKey.stop()
        inputMonitor.stop()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        if let sourceObserver { DistributedNotificationCenter.default().removeObserver(sourceObserver) }
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        for observer in seasonObservers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !isReviewing else { return }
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
            restoreIfLayoutFlipHasFocus(origin)
            return
        }
        guard notification.object as? NSWindow === settingsWindow else { return }
        settingsState.isRecording = false
        let origin = settingsOrigin
        settingsOrigin = nil
        restoreIfLayoutFlipHasFocus(origin)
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
        refreshAccess()
        popoverLayout.menu.select(nil)
        refreshSeason()
        refreshPopoverLanguage()
        popoverLayout.layoutError = nil
        // Opening always lands on its page at once; only navigation inside the open panel animates.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { popoverLayout.page = page }
        statusPopover.contentView?.layoutSubtreeIfNeeded()
        statusPopoverAnchor = nil
        updateStatusPopoverFrame()
        statusPopover.makeKeyAndOrderFront(nil)
        updateStatusPopoverFrame()
    }

    private func navigatePopover(to page: StatusPopoverPage) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { popoverLayout.page = page }
    }

    private func performMenuItem(_ item: StatusMenuItem) {
        guard popoverLayout.menu.items.contains(item) else { return }
        switch item {
        case .toggleCorrection:
            togglePause()
        case .setUpAccess:
            openSettings()
        case .layout(let language):
            selectLayout(language)
        case .actions:
            openKeyboardPanel(useStatusItem: true)
        case .cleaning:
            openCleaningSetup()
        case .resources:
            navigatePopover(to: .resources)
        case .seasonPreview:
            seasonal.setPreviewing(!seasonal.isPreviewing)
            BrandMark.shared.setSeasonal(seasonal.isAvailable)
            refreshMenu()
            updateStatusButton()
            seasonalOverlay.update(effects: seasonal.visibleEffects)
            if seasonal.isPreviewing {
                announceSeason(rehearsal: true)
                presentSeasonIntro(rehearsal: true)
            } else if !seasonal.isAvailable {
                closeSeasonIntro(acknowledged: false)
            }
        case .seasonal(let effect):
            seasonal.setEnabled(!seasonal.selectedEffects.contains(effect), for: effect)
            seasonalOverlay.update(effects: seasonal.visibleEffects)
        case .settings:
            openSettings()
        case .quit:
            NSApplication.shared.terminate(nil)
        }
    }

    private func hoverMenuItem(_ item: StatusMenuItem, inside: Bool) {
        if inside {
            popoverLayout.menu.select(item)
        } else if popoverLayout.menu.selected == item {
            popoverLayout.menu.select(nil)
        }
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

    private func updateStatusPopoverFrame(animated: Bool = false) {
        guard let button = statusItem?.button, let window = button.window, let screen = window.screen else {
            closeStatusPopover()
            return
        }
        let anchor = statusPopoverAnchor
            ?? window.convertToScreen(button.convert(popoverAnchor(for: button), to: nil))
        if statusPopover.isVisible { statusPopoverAnchor = anchor }
        let frame = popoverLayout.frame(below: anchor, on: screen.visibleFrame)
        guard statusPopover.frame != frame else { return }
        if animated, statusPopover.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // The panel hangs from the menu bar, so it grows and shrinks at its bottom edge.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                statusPopover.animator().setFrame(frame, display: true)
            }
        } else {
            statusPopover.setFrame(frame, display: true)
        }
    }

    private func closeStatusPopover(restoreFocus: Bool = true) {
        let origin = statusPopoverOrigin
        statusPopoverOrigin = nil
        statusPopoverAnchor = nil
        guard statusPopover.isVisible else { return }
        statusPopover.orderOut(nil)
        if restoreFocus { restoreIfLayoutFlipHasFocus(origin) }
    }

    /// A double tap of Shift is recorded while Settings waits for a shortcut, and acts as one when it is the shortcut.
    private func handleDoubleShift() {
        if settingsState.isRecording {
            registerShortcut(.doubleShift, saving: true)
        } else if hotKey.registeredShortcut == .doubleShift {
            handleHotKey()
        }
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
        refreshAccess()
        settingsState.selected = settingsControls.first ?? .refreshAccess
        settingsState.showsCursor = false
        settingsState.isRecording = false
        settingsState.message = nil
    }

    private func makeSettingsWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = String(localized: "LayoutFlip Settings")
        // The page opens with its own heading, so the bar keeps only the window buttons; content fades out below it.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 420, height: 420)
        window.delegate = self
        window.contentViewController = NSHostingController(
            rootView: SettingsContent(
                state: settingsState, preferences: preferences, exceptions: exceptions, profiles: profiles
            ) {
                [weak self] in self?.performSetting($0)
            }
        )
        window.setContentSize(NSSize(width: 480, height: 640))
        window.center()
        settingsWindow = window
        return window
    }

    private func handleSettingsKey(_ event: NSEvent) -> NSEvent? {
        guard !cleaningInput.isActive else { return nil }
        if statusPopover.isVisible, event.window === statusPopover { return handlePopoverKey(event) }
        let inSettingsWindow = settingsWindow?.isKeyWindow == true && event.window === settingsWindow
        guard inSettingsWindow else { return event }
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
                settingsState.message = String(localized: "Include Control, Option, or Command, or press Shift twice.")
            }
            return nil
        }
        let controls = settingsControls
        if key == kVK_Tab, modifiers.subtracting(.shift).isEmpty {
            guard settingsState.showsCursor else {
                // The first Tab only reveals the cursor where it already is.
                settingsState.showsCursor = true
                return nil
            }
            let index = controls.firstIndex(of: settingsState.selected) ?? 0
            let step = modifiers.contains(.shift) ? controls.count - 1 : 1
            settingsState.selected = controls[(index + step) % controls.count]
            return nil
        }
        guard modifiers.isEmpty else { return event }
        switch key {
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
            if event.isARepeat { return nil }
            if settingsState.showsCursor {
                performSetting(settingsState.selected)
            } else {
                settingsState.showsCursor = true
            }
            return nil
        case kVK_Escape:
            settingsWindow?.performClose(nil)
            return nil
        default:
            return event
        }
    }

    /// Menu-style keys for the panel under the menu bar icon.
    private func handlePopoverKey(_ event: NSEvent) -> NSEvent? {
        let key = Int(event.keyCode)
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command {
            switch key {
            case kVK_ANSI_Comma: performMenuItem(.settings)
            case kVK_ANSI_Q: performMenuItem(.quit)
            default: return event
            }
            return nil
        }
        guard popoverLayout.page == .menu else {
            guard key == kVK_Escape, modifiers.isEmpty else { return event }
            navigatePopover(to: .menu)
            return nil
        }
        if key == kVK_Tab, modifiers.subtracting(.shift).isEmpty {
            popoverLayout.menu.move(backward: modifiers.contains(.shift))
            return nil
        }
        guard modifiers.isEmpty else { return event }
        switch key {
        case kVK_DownArrow:
            popoverLayout.menu.move(backward: false)
        case kVK_UpArrow:
            popoverLayout.menu.move(backward: true)
        case kVK_RightArrow where popoverLayout.menu.selected == .resources:
            performMenuItem(.resources)
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
            if !event.isARepeat, let selected = popoverLayout.menu.selected { performMenuItem(selected) }
        case kVK_Escape:
            closeStatusPopover()
        default:
            return event
        }
        return nil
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
            refreshAccess()
        case .accessibility:
            inputAccess.request(.accessibility)
            refreshAccess()
        case .refreshAccess:
            refreshAccess()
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
        alert.informativeText = String(localized: "Choose how LayoutFlip corrects the keyboard layout in this application.")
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

    /// Re-reads the input permissions for Settings and the menu bar mark.
    private func refreshAccess() {
        let access = inputAccess.currentAccess()
        if settingsState.access != access { settingsState.access = access }
        updateStatusButton()
    }

    /// The system posts nothing when input permissions are granted, so look again while the mark asks for them.
    private func pollAccess(_ isMissing: Bool) {
        guard isMissing != (accessPoll != nil) else { return }
        accessPoll?.invalidate()
        accessPoll = isMissing ? Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshAccess() }
        } : nil
    }

    private func updateStatusButton() {
        let state = statusIcon
        let label = switch state {
        case .accessRequired: String(localized: "LayoutFlip, access required")
        case .paused: String(localized: "LayoutFlip, correction paused")
        case .suggestion: String(localized: "LayoutFlip, correction available")
        case .idle: String(localized: "LayoutFlip")
        }
        let icon = menuBarIcon(for: state)
        pollAccess(state == .accessRequired)
        guard let button = statusItem?.button else { return }
        let metrics = ResourceIndicator.allCases.filter { resources.enabled.contains($0) }.map { indicator in
            let value = indicator.fraction(in: resources.latest)?.formatted(.percent.precision(.fractionLength(0)))
                ?? String(localized: "Unavailable")
            return "\(indicator.name) \(value)"
        }
        let description = ([label] + metrics).joined(separator: ", ")
        let image = ResourceStatusImage.make(
            enabled: resources.enabled, sample: resources.latest, appearance: button.effectiveAppearance,
            leadingIcon: icon
        ) ?? icon ?? NSImage(systemSymbolName: "keyboard", accessibilityDescription: label)
        button.image = image
        button.title = image == nil ? "ї" : ""
        button.toolTip = description
        button.setAccessibilityLabel(description)
        if statusPopover.isVisible { updateStatusPopoverFrame() }
    }

    private func showPassiveSuggestion(_ value: MacLayoutSuggestion) {
        let content = ClickThroughHostingView(rootView: LayoutSuggestionView(
            candidate: value.candidate,
            shortcutTitle: hotKey.registeredShortcut == nil ? nil : settingsState.shortcut,
            openActions: { [weak self] in self?.openKeyboardPanel(useStatusItem: false) }
        ))
        guard let frame = suggestionFrame(for: value, size: content.fittingSize) else { return }
        suggestionPanel.present(content, frame: frame)
    }

    private func openKeyboardPanel(useStatusItem: Bool) {
        guard keyboardSession == nil else { return }
        let value = suggestion
        let selection = inputMonitor.captureSelection()
        let menu = LayoutKeyboardMenu(
            hasSuggestion: value != nil, canCorrectSelection: selection != nil,
            hasLastCorrection: inputMonitor.hasLastCorrection
        )
        let origin = statusPopoverOrigin ?? NSWorkspace.shared.frontmostApplication
        let session = KeyboardSession(origin: origin, suggestion: value, selection: selection, menu: menu)
        let content = ClickThroughHostingView(rootView: keyboardMenuView(for: session))
        let size = content.fittingSize
        let nearWord = useStatusItem ? nil : value.flatMap { suggestionFrame(for: $0, size: size) }
        guard let frame = nearWord ?? statusPanelFrame(size: size) else { return }
        closeStatusPopover(restoreFocus: false)
        keyboardSession = session
        suggestionPanel.present(content, frame: frame, keyHandler: { [weak self] in self?.handlePanelKey($0) == true })
    }

    private func keyboardMenuView(for session: KeyboardSession) -> KeyboardMenuContent {
        KeyboardMenuContent(
            menu: session.menu, candidate: session.suggestion?.candidate,
            isPaused: preferences.isPaused,
            perform: { [weak self] in self?.performKeyboardAction($0) },
            hover: { [weak self] in self?.hoverKeyboardAction($0) }
        )
    }

    private func hoverKeyboardAction(_ action: LayoutKeyboardAction) {
        guard var session = keyboardSession, session.menu.selected != action else { return }
        session.menu.select(action)
        keyboardSession = session
        suggestionPanel.updateKeyboardContent(keyboardMenuView(for: session))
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
        suggestionPanel.updateKeyboardContent(keyboardMenuView(for: session))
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
        if restoreFocus { restoreIfLayoutFlipHasFocus(session.origin) }
        if discardSuggestion, let id = session.suggestion?.id, suggestion?.id == id {
            updateSuggestion(nil)
            inputMonitor.resolveSuggestion(id, action: .keep)
        }
    }

    private func restoreIfLayoutFlipHasFocus(_ origin: NSRunningApplication?) {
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
    case menu, resources
}

@Observable @MainActor
private final class StatusPopoverLayout {
    var page = StatusPopoverPage.menu
    var menu = StatusMenu(access: InputAccess(canMonitorInput: false, canUseAccessibility: false))
    var language: LayoutLanguage?
    var layoutError: String?
    var contentHeight: CGFloat = 420

    func frame(below anchor: NSRect, on visibleFrame: NSRect) -> NSRect {
        let available = visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(320, floor(available.width))
        let top = min(available.maxY, anchor.minY - 6)
        let height = min(640, max(1, top - available.minY), contentHeight)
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

/// The panel under the menu bar icon: one sheet of Liquid Glass that holds the menu or the resource page.
private struct StatusPopoverContent: View {
    let monitor: MacResourceMonitor
    let seasonal: MacSeasonalPreferences
    let layout: StatusPopoverLayout
    let settings: SettingsNavigation
    let preferences: MacLayoutKeyboardPreferences
    let resizePopover: () -> Void
    let perform: (StatusMenuItem) -> Void
    let hover: (StatusMenuItem, Bool) -> Void
    let back: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                ZStack(alignment: .top) {
                    page
                }
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                    guard height > 0, height != layout.contentHeight else { return }
                    layout.contentHeight = height
                    resizePopover()
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            // The panel sizes itself to its content; a scroller would only flash while it resizes.
            .scrollIndicators(.never)
            .onChange(of: layout.menu.selected) { _, item in
                if let item { proxy.scrollTo(item) }
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: LayoutFlipStyle.panelRadius))
        .clipShape(.rect(cornerRadius: LayoutFlipStyle.panelRadius))
        .tint(LayoutFlipStyle.accent)
    }

    @ViewBuilder private var page: some View {
        switch layout.page {
        case .menu:
            StatusMenuView(
                menu: layout.menu, access: settings.access, language: layout.language,
                layoutError: layout.layoutError, isPaused: preferences.isPaused,
                shortcut: settings.shortcut.isEmpty ? nil : settings.shortcut,
                resources: monitor.enabled, sample: monitor.latest,
                seasonalEffects: seasonal.selectedEffects, isPreviewingSeason: seasonal.isPreviewing,
                perform: perform, hover: hover
            )
            .transition(.blurReplace)
        case .resources:
            ResourceDashboardView(
                enabled: monitor.enabled, sample: monitor.latest, pressure: monitor.pressure,
                diskRates: monitor.diskRates, history: monitor.history, timestamp: monitor.timestamp,
                setEnabled: { monitor.setEnabled($0, for: $1) }, back: back
            )
            .padding(14)
            .transition(.blurReplace)
        }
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
    let start: () -> Void
    let cancel: () -> Void

    var body: some View {
        CleaningSetupView(
            selection: $state.duration, message: state.message, isStarting: state.isStarting,
            start: start, cancel: cancel
        )
        .background {
            WindowBackdrop()
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }
}

@Observable @MainActor
private final class SettingsNavigation {
    var access = InputAccess(canMonitorInput: false, canUseAccessibility: false)
    var shortcut = ""
    var selected: LayoutSettingsControl = .recordHotKey
    /// The keyboard cursor is drawn only after a key press, like the system focus ring.
    var showsCursor = false
    var isRecording = false
    var message: String?
    var importMessage: String?
}

private struct SettingsContent: View {
    let state: SettingsNavigation
    let preferences: MacLayoutKeyboardPreferences
    let exceptions: MacLayoutExceptions
    let profiles: MacLayoutApplicationProfiles
    let perform: (LayoutSettingsControl) -> Void

    var body: some View {
        LayoutKeyboardSettingsView(
            access: state.access, exceptions: exceptions.entries, shortcut: state.shortcut,
            isRecording: state.isRecording, isPaused: preferences.isPaused,
            isAutomaticReplacementEnabled: preferences.isAutomaticReplacementEnabled,
            selected: state.selected, showsKeyboardCursor: state.showsCursor, message: state.message,
            profiles: profiles.entries, importMessage: state.importMessage,
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            perform: perform
        )
        // Scrolled content must not show through the title bar: cut it at the safe area with a short fade.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 12)
                Color.black
            }
        }
        .background {
            WindowBackdrop()
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }
}

/// The seasonal introduction on its own sheet of glass.
private struct SeasonIntroContent: View {
    let seasonal: MacSeasonalPreferences
    let toggle: (SeasonalEffect) -> Void
    let close: () -> Void

    var body: some View {
        SeasonalIntroView(effects: seasonal.selectedEffects, toggle: toggle, close: close)
            .glassEffect(.regular, in: .rect(cornerRadius: LayoutFlipStyle.panelRadius))
            .clipShape(.rect(cornerRadius: LayoutFlipStyle.panelRadius))
    }
}

/// Keyboard actions, inset so the glass has room for its shadow.
private struct KeyboardMenuContent: View {
    let menu: LayoutKeyboardMenu
    let candidate: LayoutCandidate?
    let isPaused: Bool
    let perform: (LayoutKeyboardAction) -> Void
    let hover: (LayoutKeyboardAction) -> Void

    var body: some View {
        LayoutKeyboardMenuView(
            menu: menu, candidate: candidate, isPaused: isPaused, perform: perform, hover: hover
        )
        .padding(LayoutFlipStyle.glassMargin)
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

    func present(_ content: ClickThroughHostingView<LayoutSuggestionView>, frame: CGRect) {
        keyHandler = nil
        keyboardContent = nil
        contentView = content
        setFrame(frame, display: true)
        orderFrontRegardless()
    }

    func present(
        _ hosting: ClickThroughHostingView<KeyboardMenuContent>, frame: CGRect,
        keyHandler: @escaping (NSEvent) -> Bool
    ) {
        self.keyHandler = keyHandler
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
