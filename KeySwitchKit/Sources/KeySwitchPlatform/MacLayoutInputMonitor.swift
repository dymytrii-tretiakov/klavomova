import AppKit
import ApplicationServices
import Carbon
import KeySwitchCore
import OSLog
import Synchronization

@MainActor
public final class MacLayoutInputMonitor {
    private let spelling: any LayoutSpelling
    private let exceptions: MacLayoutExceptions
    private let profiles: MacLayoutApplicationProfiles
    private let automaticReplacement: AutomaticReplacementPermission
    private let onCandidate: @Sendable (LayoutCandidate) -> Void
    private let onDecision: @Sendable (LayoutDetection) -> Void
    private let onSuggestion: @MainActor @Sendable (MacLayoutSuggestion?) -> Void
    private let suggestionOwnsClick: @MainActor (CGPoint) -> Bool
    private let keyboardPanelOwnsKeys: @MainActor @Sendable () -> Bool
    private let isRegisteredHotKey: @MainActor (UInt16, CGEventFlags) -> Bool
    private let isExpectedPanelActivation: @MainActor (pid_t) -> Bool
    private var isPaused = false
    private var permissionTimer: Timer?
    private var eventTap: KeyboardEventTap?
    private let explicitCorrection = MacExplicitLayoutCorrection()

    public init(
        spelling: any LayoutSpelling = MacLayoutSpelling(),
        exceptions: MacLayoutExceptions = MacLayoutExceptions(),
        profiles: MacLayoutApplicationProfiles = MacLayoutApplicationProfiles(),
        allowAutomaticReplacement: Bool = false,
        onCandidate: @escaping @Sendable (LayoutCandidate) -> Void = { _ in },
        onDecision: @escaping @Sendable (LayoutDetection) -> Void = { _ in },
        onSuggestion: @escaping @MainActor @Sendable (MacLayoutSuggestion?) -> Void = { _ in },
        suggestionOwnsClick: @escaping @MainActor (CGPoint) -> Bool = { _ in false },
        keyboardPanelOwnsKeys: @escaping @MainActor @Sendable () -> Bool = { false },
        isRegisteredHotKey: @escaping @MainActor (UInt16, CGEventFlags) -> Bool = { _, _ in false },
        isExpectedPanelActivation: @escaping @MainActor (pid_t) -> Bool = { _ in false }
    ) {
        self.spelling = spelling
        self.exceptions = exceptions
        self.profiles = profiles
        automaticReplacement = AutomaticReplacementPermission(enabled: allowAutomaticReplacement)
        self.onCandidate = onCandidate
        self.onDecision = onDecision
        self.onSuggestion = onSuggestion
        self.suggestionOwnsClick = suggestionOwnsClick
        self.keyboardPanelOwnsKeys = keyboardPanelOwnsKeys
        self.isRegisteredHotKey = isRegisteredHotKey
        self.isExpectedPanelActivation = isExpectedPanelActivation
    }

    public func start() {
        guard permissionTimer == nil else { return }
        refreshAccess()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAccess() }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    public func stop() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        stopTap()
    }

    public func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if permissionTimer != nil { refreshAccess() }
    }

    public func setAutomaticReplacementEnabled(_ enabled: Bool) {
        automaticReplacement.setEnabled(enabled)
    }

    public var selectedLanguage: LayoutLanguage? { MacKeyboardLayout.selected()?.language }

    public func selectInputLayout(_ language: LayoutLanguage) -> Bool {
        MacKeyboardLayout.select(language)
    }

    public func switchInputLayout() -> Bool {
        MacKeyboardLayout.switchEnglishAndUkrainian()
    }

    public func resolveSuggestion(_ id: UUID, action: LayoutSuggestionAction, returningFocus: Bool = false) {
        eventTap?.resolveSuggestion(id, action: action, returningFocus: returningFocus)
    }

    public var hasLastCorrection: Bool { explicitCorrection.hasUndo }

    public func captureSelection() -> MacLayoutSelection? {
        guard profiles.mode(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) != .disabled else {
            return nil
        }
        return explicitCorrection.captureSelection()
    }

    public func invalidateCorrectionContext() {
        eventTap?.invalidatePendingEdits()
    }

    public func correctSelection(_ snapshot: MacLayoutSelection) -> Bool {
        guard profiles.mode(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) != .disabled else {
            return false
        }
        eventTap?.invalidatePendingEdits()
        return explicitCorrection.correct(snapshot)
    }

    public func undoLastCorrection() -> Bool {
        eventTap?.invalidatePendingEdits()
        return explicitCorrection.undo()
    }

    private func refreshAccess() {
        guard !isPaused, MacInputAccess().currentAccess().isReady else {
            stopTap()
            return
        }
        if eventTap == nil, let layouts = MacKeyboardLayouts() {
            eventTap = KeyboardEventTap(
                layouts: layouts, spelling: spelling, exceptions: exceptions, profiles: profiles,
                automaticReplacement: automaticReplacement,
                onCandidate: onCandidate, onDecision: onDecision,
                onSuggestion: onSuggestion, suggestionOwnsClick: suggestionOwnsClick,
                keyboardPanelOwnsKeys: keyboardPanelOwnsKeys, isRegisteredHotKey: isRegisteredHotKey,
                isExpectedPanelActivation: isExpectedPanelActivation, explicitCorrection: explicitCorrection
            )
        }
    }

    private func stopTap() {
        eventTap?.stop()
        eventTap = nil
    }
}

struct KeyboardObservation: Sendable {
    let sequence: UInt64
    let input: Input
    let observedAt = ContinuousClock.now

    var key: Key? {
        guard case .key(let key) = input else { return nil }
        return key
    }

    enum Input: Sendable {
        case key(Key)
        case reset
        case sourceChanged(MacKeyboardLayout)
        case possibleSourceShortcut
    }

    struct Key: Sendable {
        let keyCode: UInt16
        let flags: CGEventFlags
        let keyboardType: UInt32
        let layout: MacKeyboardLayout
        let frontmostPID: pid_t
        var correctionMode: LayoutCorrectionMode = .automatic
        var automaticReplacementToken: UUID?
    }
}

final class AutomaticReplacementPermission: Sendable {
    private let enabledToken: Mutex<UUID?>

    init(enabled: Bool) {
        enabledToken = Mutex(enabled ? UUID() : nil)
    }

    var token: UUID? { enabledToken.withLock { $0 } }

    func setEnabled(_ enabled: Bool) {
        enabledToken.withLock {
            if enabled {
                if $0 == nil { $0 = UUID() }
            } else {
                $0 = nil
            }
        }
    }

    func isEnabled(for token: UUID) -> Bool {
        enabledToken.withLock { $0 == token }
    }

    func replaceIfEnabled(for token: UUID, _ replace: () -> Bool) -> Bool {
        // Serialize the final write with changes to the setting.
        enabledToken.withLock { $0 == token && replace() }
    }
}

private final class KeyboardEditRevision: Sendable {
    private let sequence = Mutex<UInt64>(0)

    @discardableResult
    func advance() -> UInt64 {
        sequence.withLock {
            $0 &+= 1
            return $0
        }
    }

    func isCurrent(_ observedSequence: UInt64) -> Bool {
        sequence.withLock { $0 == observedSequence }
    }
}

private enum KeyboardWork: Sendable {
    case input(KeyboardObservation)
    case validate(UUID)
    case resolve(UUID, LayoutSuggestionAction, returningFocus: Bool)
}

private struct PendingLayoutSuggestion {
    let id: UUID
    let observation: KeyboardObservation
    let key: KeyboardObservation.Key
    let editor: MacLayoutTextEditor
    let candidate: LayoutCandidate
    let replacement: LayoutReplacement
    let context: LayoutCorrectionContext
    let exception: LayoutException
}

@MainActor
private final class SuggestionDelivery {
    private let onSuggestion: @MainActor @Sendable (MacLayoutSuggestion?) -> Void
    private(set) var visibleSequence: UInt64?

    init(_ onSuggestion: @escaping @MainActor @Sendable (MacLayoutSuggestion?) -> Void) {
        self.onSuggestion = onSuggestion
    }

    func show(_ suggestion: MacLayoutSuggestion, sequence: UInt64, revision: KeyboardEditRevision) -> Bool {
        guard revision.isCurrent(sequence) else { return false }
        visibleSequence = sequence
        onSuggestion(suggestion)
        return true
    }

    func dismiss() {
        guard visibleSequence != nil else { return }
        visibleSequence = nil
        onSuggestion(nil)
    }

    func dismissIfStale(revision: KeyboardEditRevision) {
        if let visibleSequence, !revision.isCurrent(visibleSequence) { dismiss() }
    }
}

@MainActor
private final class KeyboardEventTap: NSObject {
    private let continuation: AsyncStream<KeyboardWork>.Continuation
    private let worker: Task<Void, Never>
    private let delivery: SuggestionDelivery
    private let profiles: MacLayoutApplicationProfiles
    private let automaticReplacement: AutomaticReplacementPermission
    private let suggestionOwnsClick: @MainActor (CGPoint) -> Bool
    private let keyboardPanelOwnsKeys: @MainActor @Sendable () -> Bool
    private let isRegisteredHotKey: @MainActor (UInt16, CGEventFlags) -> Bool
    private let isExpectedPanelActivation: @MainActor (pid_t) -> Bool
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let editRevision = KeyboardEditRevision()

    init?(
        layouts: MacKeyboardLayouts,
        spelling: any LayoutSpelling,
        exceptions: MacLayoutExceptions,
        profiles: MacLayoutApplicationProfiles,
        automaticReplacement: AutomaticReplacementPermission,
        onCandidate: @escaping @Sendable (LayoutCandidate) -> Void,
        onDecision: @escaping @Sendable (LayoutDetection) -> Void,
        onSuggestion: @escaping @MainActor @Sendable (MacLayoutSuggestion?) -> Void,
        suggestionOwnsClick: @escaping @MainActor (CGPoint) -> Bool,
        keyboardPanelOwnsKeys: @escaping @MainActor @Sendable () -> Bool,
        isRegisteredHotKey: @escaping @MainActor (UInt16, CGEventFlags) -> Bool,
        isExpectedPanelActivation: @escaping @MainActor (pid_t) -> Bool,
        explicitCorrection: MacExplicitLayoutCorrection
    ) {
        let (stream, continuation) = AsyncStream.makeStream(
            of: KeyboardWork.self, bufferingPolicy: .bufferingNewest(64)
        )
        self.continuation = continuation
        let delivery = SuggestionDelivery(onSuggestion)
        self.delivery = delivery
        self.profiles = profiles
        self.automaticReplacement = automaticReplacement
        self.suggestionOwnsClick = suggestionOwnsClick
        self.keyboardPanelOwnsKeys = keyboardPanelOwnsKeys
        self.isRegisteredHotKey = isRegisteredHotKey
        self.isExpectedPanelActivation = isExpectedPanelActivation
        let revision = editRevision
        worker = Task.detached(priority: .userInitiated) {
            await Self.process(
                stream, continuation: continuation, revision: revision,
                layouts: layouts, spelling: spelling, exceptions: exceptions,
                automaticReplacement: automaticReplacement, onCandidate: onCandidate,
                onDecision: onDecision, delivery: delivery, keyboardPanelOwnsKeys: keyboardPanelOwnsKeys,
                explicitCorrection: explicitCorrection
            )
        }
        super.init()

        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                if let context {
                    let tap = Unmanaged<KeyboardEventTap>.fromOpaque(context).takeUnretainedValue()
                    MainActor.assumeIsolated { tap.receive(type, event: event) }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ),
        let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            ReplacementTrace.event("tap creation failed")
            stop()
            return nil
        }
        self.port = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(inputSourceChanged),
            name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil
        )
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.didActivateApplicationNotification, in: workspaceNotifications)
        observe(NSWorkspace.sessionDidResignActiveNotification, in: workspaceNotifications)
        observe(NSWorkspace.willSleepNotification, in: workspaceNotifications)
    }

    func resolveSuggestion(_ id: UUID, action: LayoutSuggestionAction, returningFocus: Bool) {
        continuation.yield(.resolve(id, action, returningFocus: returningFocus))
    }

    func invalidatePendingEdits() {
        enqueue(.reset)
    }

    func stop() {
        editRevision.advance()
        delivery.dismiss()
        DistributedNotificationCenter.default().removeObserver(self)
        for (center, observer) in observers { center.removeObserver(observer) }
        observers.removeAll()
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let port {
            CFMachPortInvalidate(port)
        }
        source = nil
        port = nil
        worker.cancel()
        continuation.finish()
    }

    private func observe(_ name: Notification.Name, in center: NotificationCenter) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
            let activatedPID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .processIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                if name == NSWorkspace.didActivateApplicationNotification,
                   let activatedPID, self.isExpectedPanelActivation(activatedPID) { return }
                self.enqueue(.reset)
            }
        }
        observers.append((center, observer))
    }

    @objc private func inputSourceChanged(_ notification: Notification) {
        if let layout = MacKeyboardLayout.selected() {
            enqueue(.sourceChanged(layout))
        } else {
            enqueue(.reset)
        }
    }

    private func receive(_ type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            enqueue(.reset)
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return
        }
        // A replacement typed by LayoutFlip itself is neither new input nor a word to check.
        if MacSyntheticTyping.isOwn(event) { return }
        if type == .leftMouseDown, suggestionOwnsClick(event.location) { return }
        let flags = event.flags
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyDown,
           keyboardPanelOwnsKeys() || isRegisteredHotKey(UInt16(clamping: keyCode), flags) { return }
        guard type == .keyDown,
              !IsSecureEventInputEnabled(),
              let layout = MacKeyboardLayout.selected(),
              let application = NSWorkspace.shared.frontmostApplication else {
            enqueue(.reset)
            return
        }
        let modifiers = flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn, .maskShift])
        if keyCode == kVK_Space, modifiers == .maskControl || modifiers == [.maskControl, .maskAlternate] {
            enqueue(.possibleSourceShortcut)
            return
        }
        guard modifiers.subtracting(.maskShift).isEmpty else {
            enqueue(.reset)
            return
        }
        // A repeated character key can open the system accent picker.
        guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 || keyCode == kVK_Delete else {
            enqueue(.reset)
            return
        }
        let keyboardType = UInt32(clamping: event.getIntegerValueField(.keyboardEventKeyboardType))
        enqueue(.key(.init(
            keyCode: UInt16(clamping: keyCode),
            flags: flags,
            keyboardType: keyboardType == 0 ? UInt32(LMGetKbdType()) : keyboardType,
            layout: layout,
            frontmostPID: application.processIdentifier,
            correctionMode: profiles.mode(for: application.bundleIdentifier),
            automaticReplacementToken: keyCode == kVK_Space ? automaticReplacement.token : nil
        )))
    }

    private func enqueue(_ input: KeyboardObservation.Input) {
        continuation.yield(.input(KeyboardObservation(sequence: editRevision.advance(), input: input)))
        if delivery.visibleSequence != nil {
            Task { @MainActor [delivery, editRevision] in delivery.dismissIfStale(revision: editRevision) }
        }
    }

    private nonisolated static func process(
        _ stream: AsyncStream<KeyboardWork>,
        continuation: AsyncStream<KeyboardWork>.Continuation,
        revision: KeyboardEditRevision,
        layouts: MacKeyboardLayouts,
        spelling: any LayoutSpelling,
        exceptions: MacLayoutExceptions,
        automaticReplacement: AutomaticReplacementPermission,
        onCandidate: @Sendable (LayoutCandidate) -> Void,
        onDecision: @Sendable (LayoutDetection) -> Void,
        delivery: SuggestionDelivery,
        keyboardPanelOwnsKeys: @MainActor @Sendable () -> Bool,
        explicitCorrection: MacExplicitLayoutCorrection
    ) async {
        var processor = KeyboardInputProcessor(layouts: layouts, spelling: spelling)
        let focus = KeyboardFocus()
        var pending: PendingLayoutSuggestion?
        var validation: Task<Void, Never>?
        defer { validation?.cancel() }
        for await work in stream {
            guard !Task.isCancelled else { break }
            switch work {
            case .validate(let id):
                guard let suggestion = pending, suggestion.id == id,
                      !(await keyboardPanelOwnsKeys()) else { continue }
                if !(await isStillValid(suggestion, revision: revision)) {
                    validation?.cancel()
                    pending = nil
                    await delivery.dismiss()
                }
            case .resolve(let id, let action, let returningFocus):
                guard let suggestion = pending, suggestion.id == id else { continue }
                validation?.cancel()
                pending = nil
                await delivery.dismiss()
                guard action != .keep, await isStillValid(
                    suggestion, revision: revision, returningFocus: returningFocus
                ) else { continue }
                if action == .remember {
                    let sequence = suggestion.observation.sequence
                    let exception = suggestion.exception
                    await MainActor.run {
                        guard revision.isCurrent(sequence) else { return }
                        exceptions.remember(exception)
                    }
                } else {
                    await apply(
                        suggestion.replacement, candidate: suggestion.candidate, in: suggestion.editor, observation: suggestion.observation,
                        key: suggestion.key, target: layouts.alternate(of: suggestion.key.layout),
                        context: suggestion.context, explicit: true, revision: revision,
                        explicitCorrection: explicitCorrection
                    )
                }
            case .input(let observation):
                validation?.cancel()
                pending = nil

                let key = observation.key
                let field = key.flatMap {
                    $0.correctionMode == .disabled ? nil : focus.textField(in: $0.frontmostPID)
                }
                let editor: MacLayoutTextEditor? = if let key, key.keyCode == kVK_Space,
                    !key.flags.contains(.maskShift), let field, revision.isCurrent(observation.sequence) {
                    MacLayoutTextEditor(field: field) {
                        focus.textField(in: key.frontmostPID).map { CFEqual(field, $0) } == true
                    }
                } else {
                    nil
                }
                if let key, key.keyCode == kVK_Space {
                    ReplacementTrace.step("space field=\(field != nil) mode=\(key.correctionMode)", observation)
                    if field == nil, key.correctionMode != .disabled {
                        ReplacementTrace.event("no field: \(focus.describeFocus(expectedPID: key.frontmostPID))")
                    }
                }
                guard let word = processor.takeWord(observation, field: field), !Task.isCancelled else { continue }
                let candidate = word.candidate
                if editor == nil {
                    ReplacementTrace.skip("no editor", observation, detail: field == nil ? "no field" : "newer input")
                }
                guard let key, let editor, let observedSelection = editor.selection(),
                      let context = await verifiedContext(
                        candidate: candidate, in: editor, observedSelection: observedSelection,
                        observation: observation, key: key, revision: revision
                      ) else {
                    processor.discardUnverifiedContext()
                    if editor != nil { ReplacementTrace.skip("context", observation) }
                    continue
                }

                let decision = processor.evaluate(word)
                onCandidate(candidate)
                onDecision(decision)

                let correction = decision.action.delivery(
                    automaticReplacementEnabled: key.automaticReplacementToken.map {
                        automaticReplacement.isEnabled(for: $0)
                    } ?? false,
                    mode: key.correctionMode
                )
                ReplacementTrace.step(
                    "decision \(decision.action) delivery \(correction) letters=\(candidate.typed.count) "
                        + "language=\(word.language)",
                    observation
                )
                guard correction != .none, !(await exceptions.contains(decision.exception)),
                      revision.isCurrent(observation.sequence) else {
                    if correction != .none { ReplacementTrace.skip("exception or newer input", observation) }
                    continue
                }

                if correction == .automaticReplacement {
                    guard key.frontmostPID != ProcessInfo.processInfo.processIdentifier,
                          let token = key.automaticReplacementToken, let replacement = LayoutReplacement(
                        decision: decision, observedSelection: context.target.caret
                    ) else { continue }
                    var automaticEditor = editor
                    automaticEditor.automaticReplacement = (automaticReplacement, token)
                    await apply(
                        replacement, candidate: candidate, in: automaticEditor, observation: observation, key: key,
                        target: layouts.alternate(of: key.layout), context: context, explicit: false, revision: revision,
                        explicitCorrection: explicitCorrection
                    )
                    continue
                }
                guard correction == .suggestion, let replacement = LayoutReplacement(
                    decision: decision, observedSelection: context.target.caret, trigger: .userRequested
                ) else { continue }
                guard context.matchesText(in: editor), replacement.verify(in: editor) == .verified(context.target) else {
                    ReplacementTrace.skip("suggestion target changed", observation)
                    continue
                }

                let target = context.target
                let id = UUID()
                let wordBounds = editor.bounds(for: target.wordRange)
                let rangeCaret = editor.bounds(for: target.caret)
                    ?? editor.bounds(for: NSRange(location: target.caret.location - 1, length: 1))
                let markerCaret = rangeCaret == nil ? editor.caretBoundsFromTextMarkers() : nil
                // Without any text bounds the suggestion sits above the field rather than not showing at all.
                let fieldFrame = wordBounds == nil && rangeCaret == nil && markerCaret == nil ? editor.frame() : nil
                let model = MacLayoutSuggestion(
                    id: id, candidate: candidate, wordBounds: wordBounds,
                    caretBounds: rangeCaret ?? markerCaret ?? fieldFrame
                )
                let source = if wordBounds != nil || rangeCaret != nil { "range" }
                    else if markerCaret != nil { "textMarker" } else if fieldFrame != nil { "field" } else { "none" }
                ReplacementTrace.step(
                    "suggestion bounds=\(source) word=\(wordBounds != nil) caret=\(model.caretBounds.map { "\($0)" } ?? "nil")",
                    observation
                )
                let shown = await delivery.show(model, sequence: observation.sequence, revision: revision)
                guard shown else { continue }
                pending = PendingLayoutSuggestion(
                    id: id, observation: observation, key: key, editor: editor,
                    candidate: candidate, replacement: replacement, context: context, exception: decision.exception
                )
                validation = Task {
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(350)) } catch { break }
                        continuation.yield(.validate(id))
                    }
                }
            }
        }
    }

    private nonisolated static func isStillValid(
        _ suggestion: PendingLayoutSuggestion, revision: KeyboardEditRevision, returningFocus: Bool = false
    ) async -> Bool {
        let sequence = suggestion.observation.sequence
        let key = suggestion.key
        let attempts = returningFocus ? 5 : 1
        for attempt in 0..<attempts {
            let focus = await MainActor.run {
                guard revision.isCurrent(sequence), AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
                      MacKeyboardLayout.selected() == key.layout else { return FocusState.invalid }
                let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
                if pid == key.frontmostPID { return FocusState.origin }
                if returningFocus, pid == ProcessInfo.processInfo.processIdentifier { return FocusState.returning }
                return FocusState.invalid
            }
            guard focus != .invalid else { return false }
            if focus == .origin,
               suggestion.context.matchesText(in: suggestion.editor),
               suggestion.replacement.verify(in: suggestion.editor) == .verified(suggestion.context.target) {
                return revision.isCurrent(sequence)
            }
            guard attempt + 1 < attempts, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return false
    }

    private nonisolated static func verifiedContext(
        candidate: LayoutCandidate,
        in editor: MacLayoutTextEditor,
        observedSelection: NSRange,
        observation: KeyboardObservation,
        key: KeyboardObservation.Key,
        revision: KeyboardEditRevision
    ) async -> LayoutCorrectionContext? {
        let deadline = observation.observedAt.advanced(by: .milliseconds(200))
        // A passive tap can observe Space before the editor commits it.
        for attempt in 0..<4 {
            let current = await MainActor.run {
                revision.isCurrent(observation.sequence) && sourceIsUnchanged(key)
            }
            guard current, ContinuousClock.now < deadline, !Task.isCancelled else {
                ReplacementTrace.skip("context stale", observation, detail: current ? "deadline" : "newer input or source")
                return nil
            }
            switch LayoutCorrectionContext.capture(in: editor, candidate: candidate, observedSelection: observedSelection) {
            case .verified(let context):
                if !revision.isCurrent(observation.sequence) { ReplacementTrace.skip("verified but newer input", observation) }
                return revision.isCurrent(observation.sequence) ? context : nil
            case .protected(let kind):
                ReplacementTrace.skip("protected", observation, detail: "\(kind)")
                return nil
            case .unverified:
                ReplacementTrace.skip("unverified", observation)
                return nil
            case .waitingForSpace:
                guard attempt < 3 else {
                    ReplacementTrace.skip("space not committed", observation)
                    return nil
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        return nil
    }

    private enum FocusState: Sendable {
        case origin, returning, invalid
    }

    private static func sourceIsUnchanged(_ key: KeyboardObservation.Key) -> Bool {
        AXIsProcessTrusted()
            && !IsSecureEventInputEnabled()
            && NSWorkspace.shared.frontmostApplication?.processIdentifier == key.frontmostPID
            && MacKeyboardLayout.selected() == key.layout
    }

    private nonisolated static func apply(
        _ replacement: LayoutReplacement,
        candidate: LayoutCandidate,
        in editor: MacLayoutTextEditor,
        observation: KeyboardObservation,
        key: KeyboardObservation.Key,
        target: MacKeyboardLayout,
        context: LayoutCorrectionContext,
        explicit: Bool,
        revision: KeyboardEditRevision,
        explicitCorrection: MacExplicitLayoutCorrection
    ) async {
        let start = explicit ? ContinuousClock.now : observation.observedAt
        let deadline = start.advanced(by: .milliseconds(200))
        @Sendable func sameInput() -> Bool {
            !Task.isCancelled && revision.isCurrent(observation.sequence)
        }
        @Sendable func isCurrent() -> Bool {
            sameInput() && ContinuousClock.now < deadline
        }

        let canReplace = await MainActor.run {
            isCurrent() && sourceIsUnchanged(key) && target.selectableSource() != nil
        }
        // Bounds how long the word may stay selected while an asynchronous host catches up: a few milliseconds per
        // read, never past the overall deadline, and not at all once the user typed again.
        var editorWaits = 0
        func waitForEditor() -> Bool {
            guard editorWaits < 12, isCurrent() else { return false }
            editorWaits += 1
            Thread.sleep(forTimeInterval: 0.004)
            return isCurrent()
        }
        guard canReplace else {
            ReplacementTrace.skip("apply", observation, detail: sameInput() ? "deadline or source" : "newer input")
            return
        }
        let result = replacement.attempt(
            in: editor, matching: context.target, isCurrent: isCurrent,
            isContextIntact: { context.matchesText(in: editor) }, waitForEditor: waitForEditor,
            trace: { ReplacementTrace.skip($0, observation, detail: "waits=\(editorWaits)") }
        )
        ReplacementTrace.step(
            "attempt \(result) current=\(sameInput()) inTime=\(ContinuousClock.now < deadline) waits=\(editorWaits)",
            observation
        )
        guard result == .replaced, isCurrent(), editor.isFocused() else { return }
        // The host may have capitalized the word after the context was captured, so the undo records what the field
        // holds now rather than what was expected.
        let writtenRange = NSRange(location: context.target.wordRange.location, length: candidate.alternate.utf16.count)
        let written = editor.text(in: writtenRange) ?? candidate.replacement(forFieldWord: context.target.fieldWord)
        let reference = LayoutFieldReference(element: editor.field)
        await MainActor.run {
            guard sameInput() else { return }
            let focus = KeyboardFocus()
            let field = reference.element
            let undoEditor = MacLayoutTextEditor(field: field) {
                focus.textField(in: key.frontmostPID).map { CFEqual(field, $0) } == true
            }
            explicitCorrection.record(
                editor: undoEditor, pid: key.frontmostPID, range: context.target.wordRange, original: candidate.typed,
                replacement: written, source: key.layout
            )
            guard isCurrent(), sourceIsUnchanged(key), let source = target.selectableSource() else { return }
            _ = TISSelectInputSource(source)
        }

    }
}

struct KeyboardInputProcessor {
    struct Word {
        let candidate: LayoutCandidate
        let language: LayoutLanguage
    }

    private let layouts: MacKeyboardLayouts
    private var lastSequence: UInt64 = 0
    private var focusedField: AXUIElement?
    private var layout: MacKeyboardLayout?
    private var waitingForSourceChange = false
    private var buffer = LayoutInputBuffer()
    private var detector: LayoutDetector

    init(layouts: MacKeyboardLayouts, spelling: any LayoutSpelling) {
        self.layouts = layouts
        detector = LayoutDetector(spelling: spelling)
    }

    mutating func evaluate(_ word: Word) -> LayoutDetection {
        detector.evaluate(word.candidate, typedLanguage: word.language)
    }

    mutating func discardUnverifiedContext() {
        buffer.reset()
        detector.resetContext()
    }

    mutating func takeWord(_ observation: KeyboardObservation, field: AXUIElement?) -> Word? {
        if observation.sequence != lastSequence &+ 1 { reset() }
        lastSequence = observation.sequence
        switch observation.input {
        case .reset:
            reset()
            return nil
        case .sourceChanged(let source):
            if layout != source {
                resetForSourceChange()
                layout = source
                waitingForSourceChange = false
            }
            return nil
        case .possibleSourceShortcut:
            resetForSourceChange()
            waitingForSourceChange = true
            return nil
        case .key(let key):
            guard let field else {
                reset()
                return nil
            }
            return process(key, field: field)
        }
    }

    private mutating func process(_ key: KeyboardObservation.Key, field: AXUIElement) -> Word? {
        if focusedField.map({ CFEqual($0, field) }) != true || (waitingForSourceChange && layout == key.layout) {
            if focusedField != nil, focusedField.map({ CFEqual($0, field) }) != true {
                ReplacementTrace.event("field changed, word reset")
            }
            reset()
        } else if layout != key.layout {
            resetForSourceChange()
        }
        focusedField = field
        layout = key.layout
        waitingForSourceChange = false

        switch Int(key.keyCode) {
        case kVK_Space where !key.flags.contains(.maskShift):
            guard let candidate = buffer.finishWord() else {
                ReplacementTrace.event("space with no word")
                detector.resetContext()
                return nil
            }
            let language: LayoutLanguage = key.layout == .ukrainian ? .ukrainian : .english
            return Word(candidate: candidate, language: language)
        case kVK_Delete where !key.flags.contains(.maskShift):
            if !buffer.backspace() { detector.resetContext() }
        default:
            if let characters = layouts.characters(
                for: key.keyCode, in: key.layout, keyboardType: key.keyboardType,
                shifted: key.flags.contains(.maskShift), capsLocked: key.flags.contains(.maskAlphaShift)
            ), characters.typed.isLetter || characters.alternate.isLetter {
                buffer.append(typed: characters.typed, alternate: characters.alternate)
            } else {
                buffer.reset()
                detector.resetContext()
            }
        }
        return nil
    }

    private mutating func resetForSourceChange() {
        if buffer.hasPendingKeys { detector.resetContext() }
        buffer.reset()
    }

    private mutating func reset() {
        focusedField = nil
        layout = nil
        waitingForSourceChange = false
        buffer.reset()
        detector.resetContext()
    }
}

struct KeyboardFocus {
    private let systemWide = AXUIElementCreateSystemWide()

    init() {
        AXUIElementSetMessagingTimeout(systemWide, 0.05)
    }

    /// Diagnostics only: the focused element's process match, role and subrole, never its text.
    func describeFocus(expectedPID: pid_t) -> String {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &value)
        guard result == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return "focus error \(result.rawValue)"
        }
        let element = unsafeDowncast(value, to: AXUIElement.self)
        var pid: pid_t = 0
        _ = AXUIElementGetPid(element, &pid)
        var role: CFTypeRef?
        var subrole: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        _ = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        return "samePID=\(pid == expectedPID) role=\(role as? String ?? "nil") subrole=\(subrole as? String ?? "nil")"
    }

    func textField(in expectedPID: pid_t) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        let field = unsafeDowncast(value, to: AXUIElement.self)
        var pid: pid_t = 0
        guard AXUIElementGetPid(field, &pid) == .success, pid == expectedPID else { return nil }

        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &role) == .success,
              let role = role as? String, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) else {
            return nil
        }

        // An expanded combo box is still edited: search fields keep their suggestion list open while typing, and
        // command or mention menus are guarded by token protection (slash commands, mentions), not by this state.

        var subrole: CFTypeRef?
        switch AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole) {
        case .attributeUnsupported, .noValue:
            return field
        case .success:
            guard let subrole = subrole as? String, subrole != kAXSecureTextFieldSubrole else { return nil }
            return field
        default:
            return nil
        }
    }
}

/// Diagnostics for the automatic replacement pipeline: which step gave up and how long after the key it was.
/// Never logs the typed text. Debug level, so nothing is stored: watch it live with
/// `/usr/bin/log stream --level debug --predicate 'subsystem == "app.layoutflip.mac"'`.
enum ReplacementTrace {
    private static let logger = Logger(subsystem: "app.layoutflip.mac", category: "replacement")

    static func event(_ message: String) {
        logger.debug("\(message, privacy: .public)")
    }

    static func skip(_ step: String, _ observation: KeyboardObservation, detail: String = "") {
        logger.debug("skip \(step, privacy: .public) \(detail, privacy: .public) +\(elapsed(observation), privacy: .public)ms")
    }

    static func step(_ step: String, _ observation: KeyboardObservation) {
        logger.debug("\(step, privacy: .public) +\(elapsed(observation), privacy: .public)ms")
    }

    private static func elapsed(_ observation: KeyboardObservation) -> Int {
        let duration = ContinuousClock.now - observation.observedAt
        return Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }
}
