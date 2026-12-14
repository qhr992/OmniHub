import AppKit

/// Checks of the pointer's effects (`OmniHub --hover-selftest`): each
/// window follows the pointer even in the background; cards rise, rows
/// light, buttons grow or light up, links underline; a press squeezes and
/// springs back; leaving puts everything back; Reduce Motion keeps the
/// light but not the movement. The pointer is a real mouse-moved event
/// handed to the window's director, as its tracking area would.
/// OMNIHUB_SNAP_DIR=<dir>: pictures of hovered states.
enum HoverSelfTest {
    private static var failures = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if !ok { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(ok || detail.isEmpty ? "" : "  — \(detail)")")
    }

    private static func settle(_ seconds: TimeInterval = 0.2) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    static func run() {
        setlinebuf(stdout)
        CalendarSource.allowPrompt = false
        FloatingDockPanel.headless = true
        let saved = ["dock.posX", "dock.posY", "main.page"].map { ($0, UserDefaults.standard.object(forKey: $0)) }

        // Home shows its icon-only buttons (a to-do's round check) only with
        // an open to-do; every to-do may be done, so one is added for the run.
        let todo = TaskStore.shared.add(title: "selftest hover home to-do", note: "", due: nil)
        mainWindow()
        card()
        menuBar()
        reduceMotion()
        if let todo { TaskStore.shared.remove(todo.id) }

        for (key, value) in saved { Prefs.set(key, value) }
        print(failures == 0 ? "RESULT: all passed" : "RESULT: \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: Helpers

    private static func all<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        var found: [T] = []
        var stack = [root]
        while let view = stack.popLast() {
            if let match = view as? T, !match.isHiddenOrHasHiddenAncestor { found.append(match) }
            stack.append(contentsOf: view.subviews)
        }
        return found
    }

    private static func scale(_ view: NSView) -> CGFloat { view.layer?.transform.m11 ?? 1 }
    /// Points the view has risen on screen.
    private static func rise(_ view: NSView) -> CGFloat {
        let ty = view.layer?.transform.m42 ?? 0
        return view.superview?.isFlipped == true ? -ty : ty
    }
    private static func shift(_ view: NSView) -> CGFloat { view.layer?.transform.m41 ?? 0 }
    private static func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.005 }
    private static func sub(_ view: NSView, _ name: String) -> Float {
        view.layer?.sublayers?.first { $0.name == name }?.opacity ?? 0
    }
    private static func washed(_ view: NSView) -> Float { sub(view, "omnihub.hover.wash") }
    private static func glow(_ view: NSView) -> Float { sub(view, "omnihub.hover.glow") }
    private static func resting(_ view: NSView) -> Bool {
        CATransform3DIsIdentity(view.layer?.transform ?? CATransform3DIdentity) && washed(view) == 0 && glow(view) == 0
    }
    private static func label(_ view: NSView) -> String { String(describing: type(of: view)) }

    /// Renders the window's layers as they stand (transforms and shadows
    /// included, unlike a cached display).
    private static func picture(_ window: NSWindow, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["OMNIHUB_SNAP_DIR"],
              let view = window.contentView, let layer = view.layer else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let scale: CGFloat = 2
        let size = view.bounds.size
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(NSColor(white: 0.09, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
        context.scaleBy(x: scale, y: scale)
        if layer.isGeometryFlipped {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        layer.render(in: context)
        guard let image = context.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    /// The halo of a lifted card, part by part (a layer rendering leaves
    /// out masked layers): the shadow alone is the card's colour, strong
    /// just outside and gone far out; the mask keeps the outside and cuts
    /// the card itself out, so the card is not darkened.
    private static func halo(_ card: NSView) {
        guard let host = card.layer, let glow = host.sublayers?.first(where: { $0.name == "omnihub.hover.glow" }),
              let mask = glow.mask as? CAShapeLayer else {
            check("a lifted card has its halo", false); return
        }
        let bounds = host.bounds
        let reach: CGFloat = 80
        // Read back at card point + reach; `shift` places the layer so that
        // its card point lands there (the glow shares the card's space,
        // the mask's own space starts `reach` out).
        func render(_ layer: CALayer, shift: CGFloat) -> (NSPoint) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
            let width = Int(bounds.width + reach * 2), height = Int(bounds.height + reach * 2)
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x: shift, y: shift)
            layer.render(in: context)
            return { point in
                let data = context.data!.assumingMemoryBound(to: UInt8.self)   // the closure keeps the context
                // Card coordinates (y up) to bitmap rows (top down).
                let x = Int(point.x + reach), y = height - 1 - Int(point.y + reach)
                let p = data + (y * width + x) * 4
                return (CGFloat(p[0]) / 255, CGFloat(p[1]) / 255, CGFloat(p[2]) / 255, CGFloat(p[3]) / 255)
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.mask = nil
        let shadow = render(glow, shift: reach)
        glow.mask = mask
        CATransaction.commit()
        let flipped = card.isFlipped
        // Just below the card's bottom edge, and far out to the side.
        let below = NSPoint(x: bounds.midX, y: flipped ? bounds.maxY + 10 : bounds.minY - 10)
        let far = NSPoint(x: bounds.maxX + 75, y: bounds.midY)
        let near = shadow(below), away = shadow(far)
        check("the halo is the card's own colour just below it (rgba \(near)) and gone far out (alpha \(away.a))",
              near.a > 0.15 && near.r > near.b + 0.05 && away.a < 0.05)

        let cut = render(mask, shift: 0)
        let inside = cut(NSPoint(x: bounds.midX, y: bounds.midY))
        let outside = cut(NSPoint(x: bounds.midX, y: flipped ? bounds.maxY + 10 : bounds.minY - 10))
        check("the halo's mask keeps the outside (alpha \(outside.a)) and cuts the card out (alpha \(inside.a))",
              outside.a > 0.9 && inside.a < 0.1 && mask.frame == bounds.insetBy(dx: -reach, dy: -reach))
    }

    // MARK: Main window

    private static func mainWindow() {
        let window = MainWindow.debugOpen(.home)
        settle()
        guard let director = HoverDirector.director(of: window), let root = window.contentView else {
            check("the main window follows the pointer", false); return
        }
        check("the main window follows the pointer, OmniHub in the background too: \(director.debugTracking)",
              director.debugTracking == "host=true moved=true always=true")

        // A quick action: it grows, its card rises.
        guard let action = all(HomeAction.self, in: root).first,
              let actions = all(ActionsTile.self, in: root).first else {
            check("Home has quick actions", false); return
        }
        director.debugMove(to: action.debugCenterInWindow)
        settle()
        check("over a quick action: it grows (×\(scale(action))) and its card rises \(rise(actions)) pt with a shadow",
              near(scale(action), 1.05) && near(rise(actions), 3) && glow(actions) == 1,
              "hovered=\(director.hovered.map(label))")
        picture(window, "hover-main-action.png")
        halo(actions)

        // A press squeezes; let go, it springs back to its hovered size.
        let pressed = director.debugPress(at: action.debugCenterInWindow)
        let squeezed = scale(action)
        settle(0.35)
        check("a press squeezes the action (×\(squeezed)), and it springs back to ×\(scale(action)) still under the pointer",
              pressed === action && near(squeezed, 0.95) && near(scale(action), 1.05))

        // A text link: lit and underlined; the card it sits on rises instead.
        let links = all(HomeLink.self, in: root)
        if let text = links.first(where: { $0.attributedTitle.string == L("All") }), let todo = all(TodoTile.self, in: root).first {
            director.debugMove(to: text.debugCenterInWindow)
            settle()
            check("over \"\(L("All"))\": lit and underlined, its card rises, the last one settles back",
                  text.debugLit && near(rise(todo), 3) && resting(actions) && resting(action),
                  "lit=\(text.debugLit) todo=\(rise(todo)) actions=\(resting(actions)) action=\(resting(action))")
        } else {
            check("Home has an \"All\" link", false)
        }

        // An icon alone: a round light, a little larger.
        if let icon = all(HomeLink.self, in: root).first(where: { $0.attributedTitle.string.trimmingCharacters(in: .whitespaces) == "\u{FFFC}" }) {
            director.debugMove(to: icon.debugCenterInWindow)
            settle()
            check("over an icon button: a round light and ×\(scale(icon))",
                  washed(icon) == 1 && near(scale(icon), 1.12), "hovered=\(director.hovered.map(label))")
            picture(window, "hover-main-icon.png")
        } else {
            check("Home has an icon button", false)
        }

        // Sidebar: the row lights, its badge leans in.
        if let row = window.debugSidebar.rows.last {
            director.debugMove(to: row.debugCenterInWindow)
            settle()
            let badge = row.subviews.first { $0 is BadgeView }
            check("over a sidebar row: it is the one under the pointer, its badge ×\(badge.map(scale) ?? 0)",
                  director.hovered.contains { $0 === row } && badge.map { near(scale($0), 1.1) } == true)
        }

        director.debugLeave()
        settle(0.5)
        let still = all(HomeTile.self, in: root).filter { !resting($0) } + all(HomeLink.self, in: root).filter { !resting($0) || $0.debugLit }
        check("the pointer gone, every card and button is back at rest", still.isEmpty, still.map(label).joined(separator: ", "))

        // Going to Home: its cards come up one after another.
        _ = MainWindow.debugOpen(.home)
        window.debugArrive()
        let cards = window.debugHome.cards
        let starts = cards.compactMap { $0.layer?.animation(forKey: "omnihub.arrive")?.beginTime }
        check("going to Home, its \(cards.count) cards come up one after another",
              starts.count == cards.count && zip(starts, starts.dropFirst()).allSatisfy { $1 > $0 + 0.03 }, "\(starts)")
        settle(0.8)

        // Settings: the topic row's chevron steps forward.
        let settings = MainWindow.debugOpen(.settings)
        settle()
        if let topic = all(SettingsTopicRow.self, in: root).first, let chevron = topic.subviews.first(where: { $0 is NSImageView }) {
            director.debugMove(to: topic.debugCenterInWindow)
            settle()
            check("over a Settings topic: its chevron steps \(shift(chevron)) pt forward", near(shift(chevron), 4))
            director.debugLeave()
            settle(0.4)
            check("…and back when the pointer leaves", near(shift(chevron), 0))
        } else {
            check("Settings lists its topics", false)
        }
        _ = settings
    }

    // MARK: Card

    private static func card() {
        let todo = TaskStore.shared.add(title: "selftest hover to-do", note: "", due: nil)
        defer { if let todo { TaskStore.shared.remove(todo.id) } }
        _ = FloatingDockPanel.debugCardSize(page: .home, x: 0.5, y: 0)
        settle()
        guard let panel = FloatingDockPanel.debugPanel, let director = HoverDirector.director(of: panel),
              let root = panel.contentView else {
            check("the card follows the pointer", false); return
        }
        check("the card follows the pointer, OmniHub in the background too: \(director.debugTracking)",
              director.debugTracking == "host=true moved=true always=true")

        // The entry icons along the top: plain buttons, the default light.
        let nav = all(NSButton.self, in: root).filter { $0.action == NSSelectorFromString("navTapped:") }
        if let icon = nav.first {
            director.debugMove(to: icon.debugCenterInWindow)
            settle()
            check("over an entry icon (\(icon.toolTip ?? "?")): a round light and ×\(scale(icon))",
                  washed(icon) == 1 && near(scale(icon), 1.12))
            let pressed = director.debugPress(at: icon.debugCenterInWindow)
            let squeezed = scale(icon)
            settle(0.35)
            check("a press squeezes it (×\(squeezed)), then it springs back (×\(scale(icon)))",
                  pressed === icon && near(squeezed, 0.88) && near(scale(icon), 1.12))
        } else {
            check("the card has entry icons", false)
        }

        // A to-do row lights, without moving.
        if let todo, let row = all(DockTaskRow.self, in: root).first(where: { $0.taskID == todo.id }) {
            director.debugMove(to: row.debugCenterInWindow)
            settle()
            check("over a to-do: the row lights and stays put", washed(row) == 1 && CATransform3DIsIdentity(row.layer?.transform ?? CATransform3DIdentity))
            if let dir = ProcessInfo.processInfo.environment["OMNIHUB_SNAP_DIR"] {
                FloatingDockPanel.snapshot(to: URL(fileURLWithPath: dir).appendingPathComponent("hover-card-row.png"))
            }
            // A click on it (a preview) does not squeeze it.
            _ = director.debugPress(at: row.debugCenterInWindow)
            check("a press on the row does not squeeze it", CATransform3DIsIdentity(row.layer?.transform ?? CATransform3DIdentity))
            settle(0.3)
        } else {
            check("the card lists the test to-do", false)
        }

        // The ball beside the open card: lights up and grows.
        if let ball = all(DockBallView.self, in: root).first {
            director.debugMove(to: ball.debugCenterInWindow)
            settle()
            check("over the ball beside the open card: it lights and grows (×\(scale(ball)))",
                  washed(ball) == 1 && near(scale(ball), 1.08))
            director.debugLeave()
            settle(0.5)
            check("…and settles back", resting(ball))
        } else {
            check("the card has its ball", false)
        }
        // Folding the card puts whatever was lit back at rest.
        if let icon = nav.first {
            director.debugMove(to: icon.debugCenterInWindow)
            settle()
            FloatingDockPanel.closeCard()
            settle(0.5)
            check("folding the card clears what the pointer lit", director.hovered.isEmpty && resting(icon))
        } else {
            FloatingDockPanel.closeCard()
            settle()
        }
    }

    // MARK: Menu bar panel

    private static func menuBar() {
        let content = MenuBarPanel.debugContent()
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = content
        content.layoutSubtreeIfNeeded()
        settle()
        guard let director = HoverDirector.director(of: window) else {
            check("the menu bar panel follows the pointer", false); return
        }
        check("the menu bar panel follows the pointer", director.debugTracking == "host=true moved=true always=true",
              director.debugTracking)
        if let open = all(HomeLink.self, in: content).first(where: { $0.attributedTitle.string.contains(L("Open Dashboard")) }) {
            director.debugMove(to: open.debugCenterInWindow)
            settle()
            check("over \"\(L("Open Dashboard"))\": lit and underlined", open.debugLit)
        } else {
            check("the panel has its Open Dashboard link", false)
        }
        if let player = all(NowPlayingTile.self, in: content).first {
            director.debugMove(to: NSPoint(x: player.debugCenterInWindow.x, y: player.convert(player.bounds, to: nil).maxY - 8))
            settle()
            check("over the player card: it rises \(rise(player)) pt", near(rise(player), 3))
            picture(window, "hover-menubar-player.png")
        }
        if let tile = all(MetricTile.self, in: content).first {
            director.debugMove(to: tile.debugCenterInWindow)
            settle()
            check("over a system tile: it rises \(rise(tile)) pt and its edge lights", near(rise(tile), 2)
                  && (tile.layer?.borderColor.flatMap { NSColor(cgColor: $0)?.alphaComponent } ?? 0) > 0.1)
        }
        director.debugLeave()
        settle(0.4)
        window.contentView = nil
        MenuBarPanel.debugDidHide()
    }

    // MARK: Reduce Motion

    private static func reduceMotion() {
        Hover.debugReduceMotion = true
        defer { Hover.debugReduceMotion = false }
        let window = MainWindow.debugOpen(.home)
        settle()
        guard let director = HoverDirector.director(of: window), let root = window.contentView,
              let action = all(HomeAction.self, in: root).first, let actions = all(ActionsTile.self, in: root).first,
              let icon = all(HomeLink.self, in: root).first(where: { $0.attributedTitle.string.trimmingCharacters(in: .whitespaces) == "\u{FFFC}" })
        else { check("Reduce Motion: Home is laid out", false); return }
        director.debugMove(to: action.debugCenterInWindow)
        settle()
        check("Reduce Motion: the card's shadow and edge light, nothing moves",
              glow(actions) == 1 && CATransform3DIsIdentity(actions.layer?.transform ?? CATransform3DIdentity)
                && CATransform3DIsIdentity(action.layer?.transform ?? CATransform3DIdentity))
        director.debugMove(to: icon.debugCenterInWindow)
        settle()
        check("Reduce Motion: an icon lights without growing",
              washed(icon) == 1 && CATransform3DIsIdentity(icon.layer?.transform ?? CATransform3DIdentity))
        director.debugLeave()
        settle(0.4)
    }
}
