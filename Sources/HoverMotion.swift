import AppKit

/// A view with its own answer to the pointer. Views without one get the
/// default treatment if they are buttons (see `Hover.defaultStyle`).
protocol HoverReactive: NSView {
    /// The pointer came over this view (true) or left it (false).
    func hoverChanged(_ hovering: Bool)
    /// A press on this view: down (true) and let go (false).
    func pressChanged(_ pressed: Bool)
    /// Whether a press squeezes it (cards and rows that only light up: no).
    var hoverPressable: Bool { get }
}

extension HoverReactive {
    func pressChanged(_ pressed: Bool) { Hover.squeeze(self, pressed) }
    var hoverPressable: Bool { true }
}

/// The pointer's effects, in the manner of a well-made web store: things
/// under the pointer light up and lean towards it at once, and settle back
/// slowly when it leaves. Springs for movement, eased fades for colour;
/// with Reduce Motion, colour only.
enum Hover {
    /// Tests: behave as with Reduce Motion on.
    static var debugReduceMotion = false
    static var reduceMotion: Bool { debugReduceMotion || MainWindowMotion.reduceMotion }

    /// The standard web ease (0.25, 0.1, 0.25, 1).
    static let ease = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
    /// Coming in is quick; going out is slower, so a pass over a row of
    /// buttons leaves a short trail.
    static let fadeIn: CFTimeInterval = 0.16
    static let fadeOut: CFTimeInterval = 0.34

    // MARK: Building blocks

    /// Sets `keyPath` on `layer` and animates from what is on screen now.
    static func animate(_ layer: CALayer, _ keyPath: String, to value: Any?, spring: Bool = false,
                        duration: CFTimeInterval = fadeIn) {
        let from = layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: keyPath)
        CATransaction.commit()
        let animation: CABasicAnimation
        if spring {
            let bounce = CASpringAnimation(keyPath: keyPath)
            bounce.mass = 1
            bounce.stiffness = 340
            bounce.damping = 24     // a touch under critical: one soft overshoot
            bounce.duration = bounce.settlingDuration
            animation = bounce
        } else {
            animation = CABasicAnimation(keyPath: keyPath)
            animation.duration = duration
            animation.timingFunction = ease
        }
        animation.fromValue = from
        animation.toValue = value
        layer.add(animation, forKey: "omnihub.hover." + keyPath)
    }

    /// Scale about the view's centre, then `lift` points up the screen and
    /// `dx` to the right.
    static func transform(for view: NSView, scale: CGFloat, lift: CGFloat = 0, dx shift: CGFloat = 0) -> CATransform3D {
        guard let layer = view.layer else { return CATransform3DIdentity }
        let bounds = layer.bounds
        let dx = bounds.width * (0.5 - layer.anchorPoint.x), dy = bounds.height * (0.5 - layer.anchorPoint.y)
        var t = CATransform3DMakeTranslation(dx, dy, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        t = CATransform3DTranslate(t, -dx, -dy, 0)
        let up = view.superview?.isFlipped == true ? -lift : lift
        return CATransform3DConcat(t, CATransform3DMakeTranslation(shift, up, 0))
    }

    /// Moves the view to `scale` / `lift` / `dx` on a spring (the defaults:
    /// back home).
    static func move(_ view: NSView, scale: CGFloat = 1, lift: CGFloat = 0, dx: CGFloat = 0, spring: Bool = true) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let target = reduceMotion ? CATransform3DIdentity : transform(for: view, scale: scale, lift: lift, dx: dx)
        guard !CATransform3DEqualToTransform(layer.transform, target) else { return }
        animate(layer, "transform", to: NSValue(caTransform3D: target), spring: spring,
                duration: scale == 1 && lift == 0 && dx == 0 ? fadeOut : fadeIn)
    }

    /// A press: a quick squeeze, and back on a spring when let go.
    static func squeeze(_ view: NSView, _ pressed: Bool, to factor: CGFloat = 0.95, hoverScale: CGFloat? = nil) {
        if pressed {
            move(view, scale: factor, spring: false)
        } else {
            let back = view.hoverState ? (hoverScale ?? view.hoverRestScale) : 1
            move(view, scale: back, lift: view.hoverState ? view.hoverRestLift : 0)
        }
    }

    /// A soft rounded light laid over the view (or a tint of `color`),
    /// `outset` points beyond its edges.
    static func wash(_ view: NSView, _ on: Bool, alpha: CGFloat = 0.10, radius: CGFloat? = nil,
                     outset: NSSize = .zero, color: NSColor = .white) {
        view.wantsLayer = true
        guard let host = view.layer else { return }
        let wash: CALayer
        if let existing = host.sublayers?.first(where: { $0.name == washName }) {
            wash = existing
        } else {
            guard on else { return }
            wash = CALayer()
            wash.name = washName
            wash.opacity = 0
            host.insertSublayer(wash, at: 0)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let frame = host.bounds.insetBy(dx: -outset.width, dy: -outset.height)
        wash.frame = frame
        wash.cornerRadius = radius ?? min(frame.height / 2, 8)
        wash.backgroundColor = color.withAlphaComponent(alpha).cgColor
        CATransaction.commit()
        animate(wash, "opacity", to: Float(on ? 1 : 0), duration: on ? fadeIn : fadeOut)
    }

    /// Redraws the view as a crossfade from what it showed.
    static func fadeRedraw(_ view: NSView, in duration: CFTimeInterval = fadeIn) {
        if let layer = view.layer {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = duration
            fade.timingFunction = ease
            layer.add(fade, forKey: "omnihub.hover.redraw")
        }
        view.needsDisplay = true
    }

    /// How a lifted card lights what is around it. On a dark window a black
    /// shadow hardly shows; a halo of the card's own colour does.
    struct Halo {
        var color: NSColor = .black
        var opacity: Float = 0.55
        var radius: CGFloat = 16
        var drop: CGFloat = 8
        static func tinted(_ color: NSColor) -> Halo { Halo(color: color, opacity: 0.45, radius: 22, drop: 4) }
    }

    /// A card rising to the pointer: up a little, its edge brighter, a
    /// soft halo around it. The card's layer must not clip (the halo lies
    /// outside it); `radius` is its corner radius.
    static func lift(_ view: NSView, _ on: Bool, radius: CGFloat, by points: CGFloat = 3,
                     border: (rest: CGFloat, lit: CGFloat)? = (0.08, 0.20), halo: Halo = Halo()) {
        view.wantsLayer = true
        guard let host = view.layer else { return }
        view.hoverRestLift = points
        move(view, lift: on ? points : 0)
        let glow: CALayer
        if let existing = host.sublayers?.first(where: { $0.name == glowName }) {
            glow = existing
        } else {
            guard on else { return }
            glow = CALayer()
            glow.name = glowName
            glow.opacity = 0
            // Only the shadow outside the card: inside, it would darken it.
            glow.mask = CAShapeLayer()
            host.insertSublayer(glow, at: 0)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = host.bounds
        // Filled in the card's shape (which the mask cuts out): a layer with
        // nothing in it may get no shadow drawn.
        glow.backgroundColor = halo.color.cgColor
        glow.cornerRadius = radius
        glow.shadowColor = halo.color.cgColor
        glow.shadowOpacity = halo.opacity
        glow.shadowRadius = halo.radius
        glow.shadowPath = CGPath(roundedRect: host.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        glow.shadowOffset = CGSize(width: 0, height: view.isFlipped ? halo.drop : -halo.drop)
        if let mask = glow.mask as? CAShapeLayer {
            // The mask covers the halo's whole reach, the card cut out.
            let reach: CGFloat = 80
            mask.frame = host.bounds.insetBy(dx: -reach, dy: -reach)
            let outside = CGMutablePath()
            outside.addRect(mask.bounds)
            outside.addPath(CGPath(roundedRect: host.bounds.offsetBy(dx: reach, dy: reach),
                                   cornerWidth: radius, cornerHeight: radius, transform: nil))
            mask.path = outside
            mask.fillRule = .evenOdd
        }
        CATransaction.commit()
        animate(glow, "opacity", to: Float(on ? 1 : 0), duration: on ? 0.28 : fadeOut)
        if let border {
            animate(host, "borderColor", to: NSColor(white: 1, alpha: on ? border.lit : border.rest).cgColor,
                    duration: on ? fadeIn : fadeOut)
        }
    }

    // MARK: Buttons without their own answer

    enum Style: Equatable {
        /// An icon on its own: a round light behind it and a small grow.
        case icon
        /// Words without a bezel: a pill of light.
        case text
        /// A system push button or pop-up: grows a little.
        case bezel
    }

    /// What a plain button gets. Checkboxes and radio buttons: nothing.
    static func defaultStyle(for button: NSButton) -> Style? {
        if let cell = button.cell as? NSButtonCell, cell.showsStateBy.contains(.contentsCellMask) { return nil }
        if button.isBordered { return .bezel }
        let title = button.attributedTitle.string.trimmingCharacters(in: .whitespacesAndNewlines)
        // An attachment alone (an SF Symbol set as the title) is an icon too.
        let iconOnly = button.imagePosition == .imageOnly || title.isEmpty
            || title.unicodeScalars.allSatisfy { $0.value == 0xFFFC }
        return iconOnly ? .icon : .text
    }

    static func apply(_ style: Style, to button: NSButton, _ on: Bool) {
        button.hoverRestScale = style == .icon ? 1.12 : style == .bezel ? 1.03 : 1
        button.hoverRestLift = 0
        switch style {
        case .icon:
            let side = min(button.bounds.width, button.bounds.height)
            let grow = max(0, (26 - side) / 2)
            wash(button, on, alpha: 0.14, radius: (side + grow * 2) / 2,
                 outset: NSSize(width: grow, height: grow))
            move(button, scale: on ? 1.12 : 1)
        case .text:
            wash(button, on, alpha: 0.10, radius: min(button.bounds.height / 2 + 3, 9), outset: NSSize(width: 6, height: 3))
        case .bezel:
            move(button, scale: on ? 1.03 : 1)
        }
    }

    fileprivate static let washName = "omnihub.hover.wash"
    fileprivate static let glowName = "omnihub.hover.glow"
}

private var hoverStateKey = 0
private var hoverScaleKey = 0
private var hoverLiftKey = 0

extension NSView {
    /// Whether the pointer is over this view, as the window's director sees it.
    fileprivate(set) var hoverState: Bool {
        get { (objc_getAssociatedObject(self, &hoverStateKey) as? Bool) ?? false }
        set { objc_setAssociatedObject(self, &hoverStateKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
    /// Where a press springs back to while the pointer is still on it.
    var hoverRestScale: CGFloat {
        get { (objc_getAssociatedObject(self, &hoverScaleKey) as? CGFloat) ?? 1 }
        set { objc_setAssociatedObject(self, &hoverScaleKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
    var hoverRestLift: CGFloat {
        get { (objc_getAssociatedObject(self, &hoverLiftKey) as? CGFloat) ?? 0 }
        set { objc_setAssociatedObject(self, &hoverLiftKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

// MARK: - Director

/// One per window: follows the pointer over the whole window (also while
/// OmniHub is in the background, as the card usually is) and tells the
/// views under it. Rows rebuilt under a resting pointer are picked up on
/// the next move or scroll.
final class HoverDirector: NSResponder {
    private weak var window: NSWindow?
    private weak var host: NSView?
    private var area: NSTrackingArea?
    /// Under the pointer now, outermost first.
    private(set) var hovered: [NSView] = []
    private var pressed: NSView?
    private var pressedAt = Date.distantPast
    private static var monitor: Any?

    /// Starts following the pointer in `window` (again, if its content
    /// view changed).
    @discardableResult
    static func install(on window: NSWindow) -> HoverDirector {
        let director = (objc_getAssociatedObject(window, &directorKey) as? HoverDirector) ?? HoverDirector(window)
        objc_setAssociatedObject(window, &directorKey, director, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        director.attach()
        installMonitor()
        return director
    }

    static func director(of window: NSWindow?) -> HoverDirector? {
        window.flatMap { objc_getAssociatedObject($0, &directorKey) as? HoverDirector }
    }

    private init(_ window: NSWindow) {
        self.window = window
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func attach() {
        guard let view = window?.contentView, view !== host || area == nil else { return }
        if let area, let host { host.removeTrackingArea(area) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        view.addTrackingArea(area)
        self.area = area
        host = view
    }

    override func mouseMoved(with event: NSEvent) { update(at: event.locationInWindow) }
    override func mouseEntered(with event: NSEvent) { update(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { set([]) }

    /// Looks again where the pointer is (after a scroll or a rebuild).
    func refresh() {
        guard let window, window.isVisible else { set([]); return }
        let point = window.mouseLocationOutsideOfEventStream
        if let view = window.contentView, view.bounds.contains(view.convert(point, from: nil)) {
            update(at: point)
        } else {
            set([])
        }
    }

    /// The views that answer to a pointer at `point` (window coordinates).
    func targets(at point: NSPoint) -> [NSView] {
        guard let content = window?.contentView, let window, window.isVisible || FloatingDockPanel.headless else { return [] }
        guard let hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point) else { return [] }
        var chain: [NSView] = []
        var foundButton = false
        var view: NSView? = hit
        while let current = view {
            if current.isHidden || current.alphaValue < 0.01 { chain.removeAll(); foundButton = false }
            if current is HoverReactive {
                chain.append(current)
                if current is NSButton { foundButton = true }
            } else if !foundButton, let button = current as? NSButton, button.isEnabled,
                      Hover.defaultStyle(for: button) != nil {
                chain.append(current)
                foundButton = true
            }
            view = current.superview
        }
        return chain.reversed()
    }

    func update(at point: NSPoint) { set(targets(at: point)) }

    /// Everything back at rest (the window closed or folded away: no
    /// exit may come for views that went with it).
    func clear() { set([]) }

    private func set(_ views: [NSView]) {
        let leaving = hovered.filter { old in !views.contains { $0 === old } }
        let arriving = views.filter { new in !hovered.contains { $0 === new } }
        hovered = views
        for view in leaving { tell(view, false) }
        for view in arriving { tell(view, true) }
    }

    private func tell(_ view: NSView, _ on: Bool) {
        view.hoverState = on
        if let reactive = view as? HoverReactive {
            reactive.hoverChanged(on)
        } else if let button = view as? NSButton, let style = Hover.defaultStyle(for: button) {
            Hover.apply(style, to: button, on)
        }
    }

    // MARK: Presses

    /// The innermost view under `point` a press should squeeze.
    private func pressTarget(at point: NSPoint) -> NSView? {
        targets(at: point).last { view in
            if let reactive = view as? HoverReactive { return reactive.hoverPressable }
            return view is NSButton
        }
    }

    func press(at point: NSPoint) {
        guard let view = pressTarget(at: point) else { return }
        pressed = view
        pressedAt = Date()
        tellPress(view, true)
        // A button holds the pointer in its own loop until let go; this
        // runs once the app is back from it (or in a dialog the click
        // opened). At least a beat of squeeze.
        RunLoop.main.perform(inModes: [.default, .modalPanel]) { [weak self] in
            guard let self else { return }
            let wait = max(0, 0.09 - Date().timeIntervalSince(self.pressedAt))
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.release(view) }
        }
    }

    private func release(_ view: NSView) {
        guard pressed === view else { return }
        pressed = nil
        tellPress(view, false)
        // Whatever the press rebuilt now lies under the pointer. (Tests
        // leave the real pointer out of it.)
        if !FloatingDockPanel.headless { refresh() }
    }

    private func tellPress(_ view: NSView, _ down: Bool) {
        if let reactive = view as? HoverReactive {
            reactive.pressChanged(down)
        } else {
            let style = (view as? NSButton).flatMap(Hover.defaultStyle)
            Hover.squeeze(view, down, to: style == .icon ? 0.88 : 0.95)
        }
    }

    private static func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .scrollWheel]) { event in
            guard let director = director(of: event.window) else { return event }
            if event.type == .leftMouseDown {
                director.press(at: event.locationInWindow)
            } else {
                // The content moves under a still pointer.
                DispatchQueue.main.async { director.refresh() }
            }
            return event
        }
    }

    // MARK: Tests

    var debugTracking: String {
        guard let area, let host else { return "none" }
        let options = area.options
        return "host=\(host === window?.contentView) moved=\(options.contains(.mouseMoved)) always=\(options.contains(.activeAlways))"
    }

    /// A real mouse-moved event, as the tracking area would deliver it.
    func debugMove(to point: NSPoint) {
        guard let window else { return }
        if let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
            mouseMoved(with: event)
        }
    }

    func debugLeave() { clear() }

    /// A press now; it lets go once the run loop is back in default mode.
    func debugPress(at point: NSPoint) -> NSView? {
        let target = pressTarget(at: point)
        press(at: point)
        return target
    }
}

private var directorKey = 0

extension NSView {
    /// This view's centre in its window.
    var debugCenterInWindow: NSPoint {
        let rect = convert(bounds, to: nil)
        return NSPoint(x: rect.midX, y: rect.midY)
    }
}
