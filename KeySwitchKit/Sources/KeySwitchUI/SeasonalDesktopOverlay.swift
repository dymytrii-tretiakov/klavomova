import AppKit
import KeySwitchCore
import QuartzCore

/// A window the snow can lie on: an identity that survives moves and resizes, and a frame.
public struct SeasonalDesktopWindow: Equatable, Sendable {
    /// The window server's number for the window, or anything else that stays the same while the window lives.
    public let id: Int
    public let frame: CGRect

    public init(id: Int, frame: CGRect) {
        self.id = id
        self.frame = frame
    }
}

/// The Dock's frame as last read, kept through readings that fail. One failed reading is a busy or relaunching
/// Dock far more often than a Dock that is gone, and dropping the frame at once would shake all the snow off it.
struct SeasonalDockMemory {
    /// Failed readings in a row after which the Dock counts as gone.
    static let patience = 3

    private(set) var frame: CGRect?
    private var misses = 0

    /// Takes one reading and returns the frame to go by. A frame applies at once, a missing one only after
    /// `patience` readings in a row.
    mutating func take(_ reading: CGRect?) -> CGRect? {
        if let reading {
            frame = reading
            misses = 0
        } else {
            misses += 1
            if misses >= Self.patience { frame = nil }
        }
        return frame
    }
}

/// The seasonal decoration on the desktop: a string of lights under the menu bar and snow that falls over the
/// whole screen and settles on other applications' windows, on the Dock and along the bottom of the screen. One
/// click-through panel per screen, behind every window; nothing exists while no effect is on.
@MainActor
public final class SeasonalDesktopOverlay {
    private struct ScreenOverlay {
        let frame: CGRect
        let panel: NSPanel
        let scene: SeasonalDesktopScene
    }

    /// Seconds between two looks at the windows while nothing moves, and while a mouse button is held (a drag
    /// may be about to start). While windows move they are read every frame.
    static let idlePoll = 0.25
    static let heldPoll = 1.0 / 15
    private static let dockPoll = 1.0
    /// Under Reduce Motion nothing animates and no display link runs; the Dock is looked at this often instead.
    private static let stillDockPoll = 2.0

    private let windows: @MainActor () -> [SeasonalDesktopWindow]
    private let dock: @MainActor () -> CGRect?
    private var effects: Set<SeasonalEffect> = []
    private var reduceMotion = false
    private var screens: [ScreenOverlay] = []
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var link: CADisplayLink?
    private var stillDockTimer: Timer?
    private var dockMemory = SeasonalDockMemory()
    private var lastTimestamp: CFTimeInterval?
    private var windowClock = 0.0
    private var dockClock = 0.0
    private var runsAtFullRate = false
    private var displayIsAsleep = false

    /// - Parameters:
    ///   - windows: the other applications' visible windows, frames in global AppKit screen coordinates. Called
    ///     about four times a second, and every frame while a window is moving.
    ///   - dock: the frame of the Dock's platter in global AppKit screen coordinates, nil when unknown or hidden.
    ///     Called about once a second.
    public init(
        windows: @escaping @MainActor () -> [SeasonalDesktopWindow], dock: @escaping @MainActor () -> CGRect? = { nil }
    ) {
        self.windows = windows
        self.dock = dock
    }

    isolated deinit {
        tearDown()
    }

    /// Window numbers of the overlay's own panels. They are left out of what `windows` returns.
    public var windowNumbers: Set<Int> {
        Set(screens.map(\.panel.windowNumber))
    }

    /// Shows the given effects; an empty set removes every window, observer and timer.
    public func update(effects: Set<SeasonalEffect>) {
        guard effects != self.effects else { return }
        self.effects = effects
        guard !effects.isEmpty else {
            tearDown()
            return
        }
        if observers.isEmpty { observe() }
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if screens.isEmpty {
            rebuild()
        } else {
            configureScenes()
        }
    }

    // MARK: Windows

    private func rebuild() {
        closePanels()
        for screen in NSScreen.screens {
            let frame = screen.frame
            let scene = SeasonalDesktopScene(geometry: SeasonalDesktopScene.Geometry(
                size: frame.size, barHeight: max(0, frame.maxY - screen.visibleFrame.maxY), scale: screen.backingScaleFactor
            ))

            let panel = OverlayPanel(
                contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.ignoresMouseEvents = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.canHide = false
            panel.animationBehavior = .none
            panel.isExcludedFromWindowsMenu = true
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            // On the desktop itself: above the wallpaper and its icons, behind every application window, so the
            // decoration never covers what the user is working in.
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow)) - 1)
            let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
            view.layer = scene.root
            view.wantsLayer = true
            panel.contentView = view
            panel.setFrame(frame, display: false)
            panel.orderFrontRegardless()
            screens.append(ScreenOverlay(frame: frame, panel: panel, scene: scene))
        }
        configureScenes()
    }

    private func configureScenes() {
        for screen in screens { screen.scene.configure(effects: effects, reduceMotion: reduceMotion) }
        windowClock = .infinity
        readDock()
        updateAnimation()
    }

    private func readDock() {
        dockClock = 0
        guard effects.contains(.snow) else {
            dockMemory = SeasonalDockMemory()
            return
        }
        let frame = dockMemory.take(dock())
        for screen in screens { screen.scene.setDock(frame.flatMap { Self.local($0, in: screen.frame) }) }
    }

    private func readWindows() {
        // The panels are below the level the host is expected to list, but nothing guarantees it.
        let own = windowNumbers
        let all = windows().filter { !own.contains($0.id) }
        let elapsed = min(windowClock, 1)
        windowClock = 0
        for screen in screens {
            screen.scene.setWindows(
                all.compactMap { window in
                    Self.local(window.frame, in: screen.frame).map { SeasonalDesktopWindow(id: window.id, frame: $0) }
                },
                elapsed: elapsed
            )
        }
    }

    private func closePanels() {
        stopAnimation()
        stopStillDockTimer()
        for screen in screens {
            screen.panel.orderOut(nil)
            screen.panel.close()
        }
        screens = []
    }

    private func tearDown() {
        closePanels()
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers = []
    }

    private func observe() {
        func watch(_ name: Notification.Name, in center: NotificationCenter, _ action: @escaping @MainActor (SeasonalDesktopOverlay) -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self { action(self) }
                }
            }
            observers.append((center, token))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        watch(NSApplication.didChangeScreenParametersNotification, in: .default) { $0.rebuild() }
        watch(NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, in: workspace) { $0.reduceMotionChanged() }
        watch(NSWorkspace.screensDidSleepNotification, in: workspace) { $0.setDisplayAsleep(true) }
        watch(NSWorkspace.screensDidWakeNotification, in: workspace) { $0.setDisplayAsleep(false) }
        watch(NSWorkspace.sessionDidResignActiveNotification, in: workspace) { $0.setDisplayAsleep(true) }
        watch(NSWorkspace.sessionDidBecomeActiveNotification, in: workspace) { $0.setDisplayAsleep(false) }
    }

    private func reduceMotionChanged() {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard reduce != reduceMotion else { return }
        reduceMotion = reduce
        configureScenes()
    }

    private func setDisplayAsleep(_ asleep: Bool) {
        displayIsAsleep = asleep
        updateAnimation()
    }

    // MARK: Animation

    private func updateAnimation() {
        updateStillDockTimer()
        guard !effects.isEmpty, !reduceMotion, !displayIsAsleep, let view = screens.first?.panel.contentView else {
            stopAnimation()
            return
        }
        guard link == nil else { return }
        let link = view.displayLink(target: DisplayLinkTarget(overlay: self), selector: #selector(DisplayLinkTarget.tick(_:)))
        runsAtFullRate = false
        link.preferredFrameRateRange = Self.frameRate(full: false)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stopAnimation() {
        link?.invalidate()
        link = nil
        lastTimestamp = nil
    }

    /// Whether the Dock has to be looked at on a timer: static snow lies on it and no display link runs to do it.
    static func readsDockOnTimer(effects: Set<SeasonalEffect>, reduceMotion: Bool, displayIsAsleep: Bool) -> Bool {
        effects.contains(.snow) && reduceMotion && !displayIsAsleep
    }

    private func updateStillDockTimer() {
        guard Self.readsDockOnTimer(effects: effects, reduceMotion: reduceMotion, displayIsAsleep: displayIsAsleep),
              !screens.isEmpty else {
            stopStillDockTimer()
            return
        }
        guard stillDockTimer == nil else { return }
        // The scene redraws its static snow when the frame it is given differs from the one it has.
        let timer = Timer.scheduledTimer(withTimeInterval: Self.stillDockPoll, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readDock() }
        }
        timer.tolerance = 0.5
        stillDockTimer = timer
    }

    private func stopStillDockTimer() {
        stillDockTimer?.invalidate()
        stillDockTimer = nil
    }

    /// Seconds between two looks at the windows. Snow has to leave a window the moment it is dragged away, so with
    /// snow on they are read every frame while any of them moves and for a moment after, and a held mouse button,
    /// the cheapest sign that one is about to, speeds the looks up. Without snow the list only keeps the pointer
    /// from disturbing the garland behind a window, and the slow rate is plenty.
    static func windowPollInterval(snow: Bool, windowsAreMoving: Bool, buttonIsHeld: Bool) -> Double {
        guard snow else { return idlePoll }
        return windowsAreMoving ? 0 : (buttonIsHeld ? heldPoll : idlePoll)
    }

    /// Falling snow and twinkling lights are fine at 30 fps; a swinging garland and snow on a window that is being
    /// moved ask for 60.
    private static func frameRate(full: Bool) -> CAFrameRateRange {
        full ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60) : CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let seconds = min(0.1, lastTimestamp.map { link.targetTimestamp - $0 } ?? link.duration)
        lastTimestamp = link.targetTimestamp
        guard seconds > 0 else { return }

        dockClock += seconds
        if dockClock >= Self.dockPoll { readDock() }

        windowClock += seconds
        let interval = Self.windowPollInterval(
            snow: effects.contains(.snow), windowsAreMoving: screens.contains { $0.scene.windowsAreMoving },
            buttonIsHeld: NSEvent.pressedMouseButtons & 1 != 0
        )
        if windowClock >= interval - 0.002 { readWindows() }

        // The panels ignore the mouse, so the pointer is read rather than tracked.
        let mouse = NSEvent.mouseLocation
        var full = false
        for screen in screens {
            let inside = screen.frame.insetBy(dx: -1, dy: -1).contains(mouse)
            let pointer = inside ? CGPoint(x: mouse.x - screen.frame.minX, y: screen.frame.maxY - mouse.y) : nil
            screen.scene.advance(by: seconds, pointer: pointer)
            full = full || screen.scene.wantsFullFrameRate
        }
        if full != runsAtFullRate {
            runsAtFullRate = full
            link.preferredFrameRateRange = Self.frameRate(full: full)
        }
    }

    /// A global AppKit rectangle in a screen's own top-left-origin coordinates; nil when it is not on that screen.
    static func local(_ rect: CGRect, in screen: CGRect) -> CGRect? {
        guard rect.intersects(screen) else { return nil }
        return CGRect(x: rect.minX - screen.minX, y: screen.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// `CADisplayLink` retains its target; going through this keeps the overlay free to deallocate.
@MainActor private final class DisplayLinkTarget: NSObject {
    weak var overlay: SeasonalDesktopOverlay?

    init(overlay: SeasonalDesktopOverlay) {
        self.overlay = overlay
    }

    @objc func tick(_ link: CADisplayLink) {
        overlay?.tick(link)
    }
}

// MARK: - Scene

/// One screen's simulation and the layer tree that shows it. Everything is composited by Core Animation: flakes
/// are small layers sharing three images, banks are shape layers rebuilt only when their profile changes, and the
/// garland is a shape layer plus three image layers per bulb. Nothing is redrawn per frame.
@MainActor
final class SeasonalDesktopScene {
    struct Geometry: Equatable {
        var size: CGSize
        /// Height of the menu bar: the garland's hooks sit on its lower edge.
        var barHeight: CGFloat
        var scale: CGFloat
    }

    private final class BankLayers {
        let host = CALayer()
        let outline = CAShapeLayer()
        let rim = CAShapeLayer()
        let body = CAShapeLayer()
        var drawn: [CGFloat] = []
        var drawnWidth: CGFloat = 0
        var drawnSquash: CGFloat = 0
    }

    private struct BulbLayers {
        let glow: CALayer
        let glass: CALayer
        let lit: CALayer
    }

    /// Layer geometry is not flipped: y grows upwards here, unlike in the simulation.
    let root = CALayer()
    let geometry: Geometry
    private(set) var garland = GarlandMotion()
    private(set) var snow = SnowMotion()
    private var random: SeasonalRandom
    private var effects: Set<SeasonalEffect> = []
    private var reduceMotion = false

    private let sprites: SeasonalSprites
    private let bankHost = CALayer()
    private let flakeHost = CALayer()
    private let garlandHost = CALayer()
    private let cableEdge = CAShapeLayer()
    private let cable = CAShapeLayer()
    private let hooks = CAShapeLayer()
    private var bulbLayers: [BulbLayers] = []
    private var bankLayers: [Int: BankLayers] = [:]
    private var flakeLayers: [CALayer] = []
    private var flakeRadii: [CGFloat] = []
    private var shownFlakes = 0
    private var snowClock = 0.0
    private var garlandWasAwake = false
    private var lastPointer: CGPoint?
    private var windowFrames: [Int: CGRect] = [:]
    private var dock: CGRect?
    /// Seconds for which the windows still count as moving after the last change.
    private var motionHold = 0.0

    init(geometry: Geometry, seed: UInt64? = nil) {
        self.geometry = geometry
        random = seed.map(SeasonalRandom.init(seed:)) ?? SeasonalRandom()
        sprites = SeasonalSprites(scale: geometry.scale)
        root.frame = CGRect(origin: .zero, size: geometry.size)
        root.masksToBounds = true
        for host in [bankHost, flakeHost, garlandHost] {
            host.frame = root.bounds
            root.addSublayer(host)
        }
        cableEdge.fillColor = nil
        cableEdge.strokeColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.3)
        cableEdge.lineWidth = 2.8
        cable.fillColor = nil
        cable.strokeColor = CGColor(srgbRed: 0.09, green: 0.15, blue: 0.12, alpha: 0.95)
        cable.lineWidth = 1.5
        for stroke in [cableEdge, cable] {
            stroke.lineCap = .round
            stroke.lineJoin = .round
            stroke.contentsScale = geometry.scale
        }
        hooks.fillColor = CGColor(srgbRed: 0.2, green: 0.22, blue: 0.24, alpha: 1)
        hooks.strokeColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.35)
        hooks.lineWidth = 0.5
        hooks.contentsScale = geometry.scale
    }

    /// True while a window moved or resized a moment ago: the windows are worth reading every frame.
    var windowsAreMoving: Bool { motionHold > 0 }

    /// A swinging garland and snow on a moving window are the only things that need more than 30 frames a second.
    var wantsFullFrameRate: Bool { garland.isAwake || snowIsBusy }

    private var snowIsBusy: Bool { effects.contains(.snow) && (windowsAreMoving || snow.hasBanksInMotion) }

    func configure(effects: Set<SeasonalEffect>, reduceMotion: Bool) {
        self.effects = effects
        self.reduceMotion = reduceMotion
        lastPointer = nil
        snowClock = 0
        motionHold = 0
        windowFrames = [:]
        garland.resize(width: effects.contains(.garland) ? geometry.size.width : 0)
        snow = SnowMotion()
        if effects.contains(.snow) {
            snow.reset(size: geometry.size, top: geometry.barHeight)
            if reduceMotion {
                snow.settleStatic(dock: dock)
            } else {
                snow.prewarm(random: &random)
            }
        }
        withoutActions {
            rebuildGarland()
            syncGarland(geometryToo: true)
            syncFlakes()
            syncBanks()
        }
    }

    /// The Dock's platter in this screen's top-left-origin coordinates; nil when it is elsewhere, hidden or
    /// unknown. Snow then lies along the bottom of the screen only.
    func setDock(_ frame: CGRect?) {
        guard frame != dock else { return }
        dock = frame
        guard effects.contains(.snow) else { return }
        if reduceMotion {
            snow.settleStatic(dock: frame)
            withoutActions { syncBanks() }
        } else {
            // Picked up with the next look at the windows, as one more edge that moved.
            motionHold = 0.5
        }
    }

    /// The windows on this screen, frames in its top-left-origin coordinates, `elapsed` seconds after the last
    /// call.
    func setWindows(_ windows: [SeasonalDesktopWindow], elapsed: Double) {
        let frames = Dictionary(windows.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
        if frames != windowFrames {
            windowFrames = frames
            motionHold = 0.5
        }
        guard effects.contains(.snow), !reduceMotion else { return }
        snow.setWindows(windows, dock: dock, elapsed: elapsed, random: &random)
        // The banks follow their windows at once, not at the snow's next step.
        withoutActions { syncBanks() }
    }

    /// Steps the simulation and moves the layers. `pointer` is in top-left-origin coordinates, nil when the
    /// pointer is on another screen.
    func advance(by seconds: Double, pointer: CGPoint?) {
        guard !reduceMotion, !effects.isEmpty, seconds > 0 else { return }
        motionHold = max(0, motionHold - seconds)
        // Over a window the user is working in that window; the decoration behind it stays out of it.
        let pointer = pointer.flatMap { point in
            dock?.contains(point) == true || windowFrames.values.contains { $0.contains(point) } ? nil : point
        }
        var velocity = CGVector.zero
        if let pointer, let lastPointer {
            velocity = CGVector(dx: (pointer.x - lastPointer.x) / seconds, dy: (pointer.y - lastPointer.y) / seconds)
        }
        lastPointer = pointer

        withoutActions {
            if effects.contains(.garland) {
                garland.movePointer(
                    to: pointer.map { CGPoint(x: $0.x, y: $0.y - geometry.barHeight) }, reduceMotion: false
                )
                garland.step(seconds: seconds)
                // One more geometry pass after the rope falls asleep puts the layers on the resting shape.
                syncGarland(geometryToo: garland.isAwake || garlandWasAwake)
                garlandWasAwake = garland.isAwake
            }
            if effects.contains(.snow) {
                snow.movePointer(to: pointer, velocity: velocity, random: &random)
                snowClock += seconds
                // Snow is slow; stepping and moving it at 30 fps halves its cost while the garland swings at 60.
                // Snow shaken by a moving window is not slow.
                if snowIsBusy || snowClock >= 1.0 / 30 - 0.002 {
                    snow.step(seconds: snowClock, random: &random)
                    snowClock = 0
                    syncFlakes()
                    syncBanks()
                }
            }
        }
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func flipped(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x, y: geometry.size.height - y)
    }

    // MARK: Garland layers

    private func rebuildGarland() {
        garlandHost.sublayers = nil
        bulbLayers = []
        guard !garland.nodes.isEmpty else { return }
        garlandHost.addSublayer(cableEdge)
        garlandHost.addSublayer(cable)

        let clips = CGMutablePath()
        for index in garland.nodes.indices where garland.pinned[index] {
            let top = flipped(garland.nodes[index].x - 2, geometry.barHeight + 4)
            clips.addRoundedRect(in: CGRect(x: top.x, y: top.y, width: 4, height: 5.5), cornerWidth: 1.2, cornerHeight: 1.2)
        }
        hooks.path = clips

        var glows: [CALayer] = []
        for index in garland.bulbs.indices {
            let art = sprites.bulbs[index % sprites.bulbs.count]
            let glow = CALayer()
            glow.contents = art.glow
            glow.bounds = CGRect(origin: .zero, size: SeasonalSprites.glowSize)
            let glass = CALayer()
            glass.contents = art.glass
            glass.bounds = CGRect(origin: .zero, size: SeasonalSprites.bulbSize)
            // The top centre of the image is the rope node the bulb swings around.
            glass.anchorPoint = CGPoint(x: 0.5, y: 1)
            let lit = CALayer()
            lit.contents = art.lit
            lit.frame = glass.bounds
            glass.addSublayer(lit)
            for layer in [glow, glass, lit] { layer.contentsScale = geometry.scale }
            glows.append(glow)
            bulbLayers.append(BulbLayers(glow: glow, glass: glass, lit: lit))
        }
        // All halos under all bulbs, so that no bulb is washed out by its neighbour's light.
        for glow in glows { garlandHost.addSublayer(glow) }
        garlandHost.addSublayer(hooks)
        for bulb in bulbLayers { garlandHost.addSublayer(bulb.glass) }
    }

    private func syncGarland(geometryToo: Bool) {
        guard !garland.nodes.isEmpty else { return }
        let bar = geometry.barHeight
        if geometryToo {
            // A Catmull-Rom spline through the nodes, restarted at every hook so that the hooks stay sharp.
            let path = CGMutablePath()
            var spanStart = 0
            for index in 1..<garland.nodes.count where garland.pinned[index] {
                Self.addSpline(through: garland.nodes[spanStart...index].map { flipped($0.x, $0.y + bar) }, to: path)
                spanStart = index
            }
            cable.path = path
            cableEdge.path = path
        }
        for (index, layers) in bulbLayers.enumerated() {
            let level = CGFloat(garland.brightness(ofBulb: index, steady: reduceMotion))
            layers.lit.opacity = Float(level)
            layers.glow.opacity = Float((0.16 + 0.62 * level) * level)
            guard geometryToo else { continue }
            let anchor = garland.nodes[garland.bulbs[index].node]
            let angle = garland.angle(ofBulb: index)
            layers.glass.position = flipped(anchor.x, anchor.y + bar)
            // With y up, a positive rotation swings the hanging bulb towards +x, like the model's angle.
            layers.glass.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            layers.glow.position = flipped(
                anchor.x + sin(angle) * SeasonalSprites.glassCenter, anchor.y + cos(angle) * SeasonalSprites.glassCenter + bar
            )
        }
    }

    private static func addSpline(through points: [CGPoint], to path: CGMutablePath) {
        guard points.count > 1 else { return }
        path.move(to: points[0])
        for index in 0..<(points.count - 1) {
            let before = points[max(0, index - 1)]
            let start = points[index]
            let end = points[index + 1]
            let after = points[min(points.count - 1, index + 2)]
            path.addCurve(
                to: end,
                control1: CGPoint(x: start.x + (end.x - before.x) / 6, y: start.y + (end.y - before.y) / 6),
                control2: CGPoint(x: end.x - (after.x - start.x) / 6, y: end.y - (after.y - start.y) / 6)
            )
        }
    }

    // MARK: Snow layers

    private func syncFlakes() {
        let flakes = snow.flakes
        while flakeLayers.count < flakes.count {
            let layer = CALayer()
            layer.contentsScale = geometry.scale
            layer.isHidden = true
            flakeHost.addSublayer(layer)
            flakeLayers.append(layer)
            flakeRadii.append(0)
        }
        for (index, flake) in flakes.enumerated() {
            let layer = flakeLayers[index]
            // The model keeps a flake at its index for life, so the look is set once per flake, not per frame.
            if flakeRadii[index] != flake.radius {
                flakeRadii[index] = flake.radius
                let sprite = sprites.flake(forRadius: flake.radius)
                let side = sprite.extent * flake.radius / sprite.radius
                layer.contents = sprite.image
                layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                layer.opacity = Float(flake.opacity)
            }
            layer.position = flipped(flake.position.x, flake.position.y)
        }
        if flakes.count != shownFlakes {
            for index in min(flakes.count, shownFlakes)..<max(flakes.count, shownFlakes) {
                flakeLayers[index].isHidden = index >= flakes.count
            }
            shownFlakes = flakes.count
        }
    }

    private func syncBanks() {
        var banks = snow.ledges
        if !snow.floor.isEmpty { banks.append(snow.floor) }
        var alive = Set<Int>()
        for bank in banks {
            alive.insert(bank.id)
            let layers = bankLayers[bank.id] ?? makeBankLayers(id: bank.id)
            // The paths are in the bank's own coordinates, so following a window is one position change.
            layers.host.position = flipped(bank.originX, bank.baseline - bank.lift)
            // Shape layers re-rasterise when their path changes, so skip changes too small to see.
            let changed = layers.drawn.count != bank.depth.count || abs(layers.drawnWidth - bank.width) > 0.01
                || abs(layers.drawnSquash - bank.squash) > 0.02
                || zip(layers.drawn, bank.depth).contains { abs($0 - $1) > 0.07 }
            guard changed else { continue }
            layers.drawn = bank.depth
            layers.drawnWidth = bank.width
            layers.drawnSquash = bank.squash
            layers.outline.path = silhouette(of: bank, inset: -0.7)
            layers.rim.path = silhouette(of: bank, inset: 0)
            layers.body.path = silhouette(of: bank, inset: 1.1)
            // A first dusting is see-through; drawn solid it would be a ruled line across the window.
            layers.host.opacity = Float(0.35 + 0.65 * SeasonalMath.smoothstep(bank.fullness / 0.25))
        }
        for (id, layers) in bankLayers where !alive.contains(id) {
            // The edge it lay on is gone; the model has turned the snow into falling particles.
            layers.host.removeFromSuperlayer()
            bankLayers[id] = nil
        }
    }

    private func makeBankLayers(id: Int) -> BankLayers {
        let layers = BankLayers()
        layers.outline.fillColor = CGColor(srgbRed: 0.2, green: 0.32, blue: 0.5, alpha: 0.4)
        layers.rim.fillColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        layers.body.fillColor = CGColor(srgbRed: 0.84, green: 0.9, blue: 0.98, alpha: 1)
        for shape in [layers.outline, layers.rim, layers.body] {
            shape.contentsScale = geometry.scale
            layers.host.addSublayer(shape)
        }
        bankHost.addSublayer(layers.host)
        bankLayers[id] = layers
        return layers
    }

    /// The bank as one closed outline in its own coordinates: x from the edge's left end, y up from its flat
    /// part. `inset` lowers the surface (positive) or raises it (negative); the change fades out as the snow
    /// thins, so nested fills vanish where there is no snow.
    private func silhouette(of bank: SnowBank, inset: CGFloat) -> CGPath {
        let radius = bank.cornerRadius
        let keep = 1 - bank.squash
        var surface = [CGPoint(x: 0, y: -radius)]
        var edge = surface
        for (bin, depth) in bank.depth.enumerated() {
            let packed = depth * keep
            let shifted = inset > 0 ? max(0, packed - inset) : packed - inset * min(1, packed / 0.6)
            let x = (CGFloat(bin) + 0.5) * bank.binWidth
            surface.append(CGPoint(x: x, y: shifted - bank.drop[bin]))
            edge.append(CGPoint(x: x, y: -bank.drop[bin]))
        }
        surface.append(CGPoint(x: bank.width, y: -radius))
        edge.append(CGPoint(x: bank.width, y: -radius))
        // Bin centres are control points and the midpoints between them are on the curve, which keeps the
        // outline smooth, never above the tallest bin and, along a corner, never outside the arc.
        let path = CGMutablePath()
        path.move(to: surface[0])
        Self.addSmoothLine(through: surface, to: path)
        guard radius > 0 else {
            path.closeSubpath()
            return path
        }
        // Back along the edge itself, corner arcs included. The Dock's platter is glass: a fill that went on
        // below its edge would show through it.
        Self.addSmoothLine(through: edge.reversed(), to: path)
        path.closeSubpath()
        return path
    }

    private static func addSmoothLine(through points: [CGPoint], to path: CGMutablePath) {
        for index in 1..<(points.count - 1) {
            let next = points[index + 1]
            path.addQuadCurve(
                to: CGPoint(x: (points[index].x + next.x) / 2, y: (points[index].y + next.y) / 2), control: points[index]
            )
        }
        path.addLine(to: points[points.count - 1])
    }
}

// MARK: - Sprites

/// Images rendered once per screen scale and shared by every layer that shows them.
@MainActor
private struct SeasonalSprites {
    struct Flake {
        let image: CGImage?
        /// Radius of the flake as drawn, and the side of the whole image, both in points.
        let radius: CGFloat
        let extent: CGFloat
    }

    struct Bulb {
        let glass: CGImage?
        let lit: CGImage?
        let glow: CGImage?
    }

    static let bulbSize = CGSize(width: 12, height: 16)
    static let glowSize = CGSize(width: 56, height: 56)
    /// Distance from the rope node to the middle of the glass.
    static let glassCenter: CGFloat = 10

    let flakes: [Flake]
    let bulbs: [Bulb]

    init(scale: CGFloat) {
        flakes = [1.1, 1.7, 2.4].map { Self.flake(radius: $0, scale: scale) }
        bulbs = [
            (1, 0.8, 0.4),       // warm gold
            (1, 0.56, 0.7),      // rose
            (0.46, 0.86, 0.73),  // mint
            (0.74, 0.62, 0.98),  // lavender
            (1, 0.66, 0.4),      // soft orange
        ].map { Self.bulb(red: $0.0, green: $0.1, blue: $0.2, scale: scale) }
    }

    func flake(forRadius radius: CGFloat) -> Flake {
        radius < 1.4 ? flakes[0] : (radius < 2.05 ? flakes[1] : flakes[2])
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private static func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: space, components: [red, green, blue, alpha]) ?? .clear
    }

    private static func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient? {
        CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))
    }

    /// Draws into a bitmap whose coordinates are points with the origin at the top-left corner.
    private static func image(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
        let width = Int((size.width * scale).rounded(.up))
        let height = Int((size.height * scale).rounded(.up))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        draw(context)
        return context.makeImage()
    }

    private static func flake(radius: CGFloat, scale: CGFloat) -> Flake {
        let margin: CGFloat = 1.2
        let extent = 2 * (radius + margin)
        let center = CGPoint(x: extent / 2, y: extent / 2)
        let picture = image(size: CGSize(width: extent, height: extent), scale: scale) { context in
            // The desktop behind can be anything, white windows included. A faintly blue body inside a soft cool
            // shadow reads as snow on dark wallpaper and is still a visible soft dot on a white window.
            if let shade = gradient([
                (0, color(0.2, 0.33, 0.52, 0.34)), (radius / (radius + margin), color(0.2, 0.33, 0.52, 0.26)),
                (1, color(0.2, 0.33, 0.52, 0)),
            ]) {
                context.drawRadialGradient(
                    shade, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius + margin, options: []
                )
            }
            if let body = gradient([
                (0, color(0.95, 0.975, 1, 1)), (0.65, color(0.86, 0.92, 1, 0.95)), (1, color(0.8, 0.88, 0.99, 0)),
            ]) {
                context.drawRadialGradient(
                    body, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius + 0.3, options: []
                )
            }
        }
        return Flake(image: picture, radius: radius, extent: extent)
    }

    /// Teardrop glass below a socket; the origin is the rope node, at the top centre of `bulbSize`.
    private static func glassPath() -> CGPath {
        let top: CGFloat = 4.8
        let bottom = GarlandMotion.bulbLength
        let half: CGFloat = 3.3
        let widest: CGFloat = 10.2
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: top))
        path.addCurve(
            to: CGPoint(x: half, y: widest),
            control1: CGPoint(x: half * 0.62, y: top), control2: CGPoint(x: half, y: widest - 3.1)
        )
        path.addCurve(
            to: CGPoint(x: 0, y: bottom),
            control1: CGPoint(x: half, y: widest + 2.4), control2: CGPoint(x: half * 0.6, y: bottom)
        )
        path.addCurve(
            to: CGPoint(x: -half, y: widest),
            control1: CGPoint(x: -half * 0.6, y: bottom), control2: CGPoint(x: -half, y: widest + 2.4)
        )
        path.addCurve(
            to: CGPoint(x: 0, y: top),
            control1: CGPoint(x: -half, y: widest - 3.1), control2: CGPoint(x: -half * 0.62, y: top)
        )
        path.closeSubpath()
        return path
    }

    private static func bulb(red: CGFloat, green: CGFloat, blue: CGFloat, scale: CGFloat) -> Bulb {
        let glassShape = glassPath()
        let middle = CGPoint(x: 0, y: glassCenter)
        func picture(_ draw: (CGContext) -> Void) -> CGImage? {
            image(size: bulbSize, scale: scale) { context in
                context.translateBy(x: bulbSize.width / 2, y: 0)
                draw(context)
            }
        }
        // Unlit: wire, socket and dark glass. The lit image fades in over it with the bulb's brightness.
        let glass = picture { context in
            context.setStrokeColor(color(0.09, 0.15, 0.12))
            context.setLineWidth(1.2)
            context.move(to: .zero)
            context.addLine(to: CGPoint(x: 0, y: 2.4))
            context.strokePath()
            context.addPath(CGPath(
                roundedRect: CGRect(x: -2, y: 2, width: 4, height: 3.7), cornerWidth: 1, cornerHeight: 1, transform: nil
            ))
            context.setFillColor(color(0.23, 0.25, 0.28))
            context.fillPath()
            context.setFillColor(color(0.62, 0.65, 0.7, 0.55))
            context.fill(CGRect(x: -2, y: 2.9, width: 4, height: 0.6))
            context.addPath(glassShape)
            context.setFillColor(color(red * 0.5, green * 0.5, blue * 0.52))
            context.fillPath()
            context.addPath(glassShape)
            context.setStrokeColor(color(red * 0.34, green * 0.34, blue * 0.38, 0.85))
            context.setLineWidth(0.6)
            context.strokePath()
            context.setFillColor(color(1, 1, 1, 0.4))
            context.fillEllipse(in: CGRect(x: -2, y: 7, width: 1.3, height: 2.5))
        }
        let lit = picture { context in
            context.saveGState()
            context.addPath(glassShape)
            context.clip()
            context.setFillColor(color(red, green, blue))
            context.fill(CGRect(x: -4, y: 4, width: 8, height: 11))
            // Hot filament: nearly white in the middle, the glass colour at the rim.
            if let core = gradient([
                (0, color(1, 1, 0.97)), (0.45, color(0.5 + red / 2, 0.5 + green / 2, 0.5 + blue / 2)),
                (1, color(red, green, blue, 0)),
            ]) {
                context.drawRadialGradient(
                    core, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: 5.2, options: []
                )
            }
            context.restoreGState()
            context.setFillColor(color(1, 1, 1, 0.85))
            context.fillEllipse(in: CGRect(x: -2, y: 7, width: 1.3, height: 2.5))
        }
        let glow = image(size: glowSize, scale: scale) { context in
            let center = CGPoint(x: glowSize.width / 2, y: glowSize.height / 2)
            if let halo = gradient([
                (0, color(red, green, blue, 0.95)), (0.3, color(red, green, blue, 0.4)), (1, color(red, green, blue, 0)),
            ]) {
                context.drawRadialGradient(
                    halo, startCenter: center, startRadius: 0, endCenter: center, endRadius: glowSize.width / 2, options: []
                )
            }
        }
        return Bulb(glass: glass, lit: lit, glow: glow)
    }
}
