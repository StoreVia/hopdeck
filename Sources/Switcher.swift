import AppKit
import Carbon.HIToolbox

/// The ⌃⌘⇥ overlay. The panel and its layers are built when pins change, not
/// when the shortcut is pressed; showing it only orders a finished window in.
final class Switcher {
    private enum Metrics {
        static let cell = CGSize(width: 104, height: 108)
        static let icon: CGFloat = 64
        static let padding: CGFloat = 18
    }

    private let store: PinStore
    private let actions: PinActions
    private let onEmpty: () -> Void
    private let panel = SwitcherPanel()
    private let highlight = CALayer()
    private let content = FlippedView()

    private var pins: [Pin] = []
    private var columns = 1
    private var selected = 0
    private var stale = true
    private var builtFor: (size: CGSize, scale: CGFloat) = (.zero, 0)

    private var ticker: Timer?
    private var tabHeldSince: TimeInterval?
    private var heldBackwards = false
    private var mouseAtShow = NSPoint.zero

    init(store: PinStore, actions: PinActions, onEmpty: @escaping () -> Void) {
        self.store = store
        self.actions = actions
        self.onEmpty = onEmpty

        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.maskImage = Self.roundedMask(radius: 24)
        panel.contentView = background
        content.wantsLayer = true
        content.autoresizingMask = [.width, .height]
        background.addSubview(content)
        highlight.backgroundColor = NSColor.white.withAlphaComponent(0.2).cgColor
        highlight.cornerRadius = 14

        panel.onKey = { [unowned self] in key($0) }
        panel.onModifiers = { [unowned self] in commitIfReleased() }
        panel.onMouse = { [unowned self] in mouse($0) }

        store.onChange.append { [unowned self] in
            stale = true
            // Coalesce, and rebuild now so the next press has nothing to do.
            DispatchQueue.main.async { [weak self] in self?.prepare() }
        }
        prepare()
        warmUp()
    }

    // MARK: Showing

    func press(backwards: Bool) {
        tabHeldSince = ProcessInfo.processInfo.systemUptime
        heldBackwards = backwards
        if panel.isVisible { step(backwards ? -1 : 1) } else { show(backwards: backwards) }
    }

    func tabReleased() { tabHeldSince = nil }

    func show(backwards: Bool = false) {
        prepare()
        guard !pins.isEmpty else { return onEmpty() }
        select(backwards ? pins.count - 1 : 0)
        mouseAtShow = NSEvent.mouseLocation
        panel.orderFrontRegardless()
        panel.makeKey()
        // Runs only while the overlay is up. It catches modifiers released before
        // the panel became key, and repeats while Tab is held.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [unowned self] _ in tick() }
        RunLoop.main.add(timer, forMode: .default)
        ticker = timer
    }

    func hide() {
        ticker?.invalidate()
        ticker = nil
        tabHeldSince = nil
        panel.orderOut(nil)
    }

    private func tick() {
        commitIfReleased()
        if let since = tabHeldSince, ProcessInfo.processInfo.systemUptime - since > 0.4 {
            tabHeldSince = since + 0.09
            step(heldBackwards ? -1 : 1)
        }
    }

    private func commitIfReleased() {
        guard panel.isVisible, !NSEvent.modifierFlags.isSuperset(of: [.command, .control]) else { return }
        commit()
    }

    private func commit() {
        guard pins.indices.contains(selected) else { return hide() }
        let pin = pins[selected]
        hide()
        actions.open(pin)
    }

    private func step(_ delta: Int) {
        guard !pins.isEmpty else { return }
        select((selected + delta + pins.count) % pins.count)
    }

    private func select(_ index: Int) {
        selected = index
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlight.frame = cellFrame(index).insetBy(dx: 3, dy: 1)
        CATransaction.commit()
    }

    // MARK: Input

    private func key(_ event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case kVK_Escape: hide()
        case kVK_Return, kVK_ANSI_KeypadEnter: commit()
        case kVK_RightArrow: step(1)
        case kVK_LeftArrow: step(-1)
        case kVK_DownArrow: if selected + columns < pins.count { select(selected + columns) }
        case kVK_UpArrow: if selected >= columns { select(selected - columns) }
        default:
            guard let digit = event.charactersIgnoringModifiers.flatMap({ Int($0) }),
                  digit > 0, pins.indices.contains(digit - 1) else { return true }
            select(digit - 1)
            commit()
        }
        return true
    }

    private func mouse(_ event: NSEvent) {
        let point = content.convert(event.locationInWindow, from: nil)
        guard let index = pins.indices.first(where: { cellFrame($0).contains(point) }) else { return }
        switch event.type {
        case .mouseMoved:
            // Ignore a pointer that was simply resting where the panel appeared.
            let now = NSEvent.mouseLocation
            if hypot(now.x - mouseAtShow.x, now.y - mouseAtShow.y) > 3 { select(index) }
        case .leftMouseUp:
            select(index)
            commit()
        case .rightMouseDown:
            select(index)
            ticker?.invalidate()
            ticker = nil
            // Returns when the menu closes, so letting go of the keys is fine here.
            NSMenu.popUpContextMenu(actions.menu(for: pins[index]), with: event, for: content)
            hide()
        default: break
        }
    }

    // MARK: Building

    private func prepare() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        else { return }
        let area = screen.visibleFrame
        if stale || builtFor.size != area.size || builtFor.scale != screen.backingScaleFactor {
            build(for: area.size, scale: screen.backingScaleFactor)
        }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: (area.midX - size.width / 2).rounded(),
                                     y: (area.midY - size.height / 2).rounded()))
    }

    private func build(for area: CGSize, scale: CGFloat) {
        stale = false
        builtFor = (area, scale)
        let cell = Metrics.cell, padding = Metrics.padding * 2
        let widest = max(1, Int((area.width * 0.9 - padding) / cell.width))
        let tallest = max(1, Int((area.height * 0.9 - padding) / cell.height))
        pins = Array(store.pins.prefix(widest * tallest))
        guard !pins.isEmpty else { return hide() }
        columns = min(pins.count, widest)
        selected = min(selected, pins.count - 1)
        let rows = (pins.count + columns - 1) / columns
        panel.setContentSize(NSSize(width: CGFloat(columns) * cell.width + padding,
                                    height: CGFloat(rows) * cell.height + padding))
        content.frame = panel.contentView!.bounds

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.layer?.sublayers = nil
        content.layer?.addSublayer(highlight)
        highlight.frame = cellFrame(selected).insetBy(dx: 3, dy: 1)
        for (index, pin) in pins.enumerated() {
            let frame = cellFrame(index)
            let icon = CALayer()
            icon.contents = Icons.image(for: pin)
            icon.frame = CGRect(x: frame.midX - Metrics.icon / 2, y: frame.minY + 12,
                                width: Metrics.icon, height: Metrics.icon)
            content.layer?.addSublayer(icon)
            content.layer?.addSublayer(text(
                pin.name, size: 12, alpha: 0.95, scale: scale,
                frame: CGRect(x: frame.minX + 8, y: frame.minY + 82, width: frame.width - 16, height: 17)))
            if index < 9 {
                content.layer?.addSublayer(text(
                    String(index + 1), size: 10, alpha: 0.45, scale: scale,
                    frame: CGRect(x: frame.minX + 6, y: frame.minY + 5, width: 14, height: 13)))
            }
        }
        CATransaction.commit()
    }

    /// Draws the window once, invisibly, so the first real press is as fast as the rest.
    private func warmUp() {
        guard !pins.isEmpty else { return }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        CATransaction.flush()
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    private func cellFrame(_ index: Int) -> CGRect {
        CGRect(x: Metrics.padding + CGFloat(index % columns) * Metrics.cell.width,
               y: Metrics.padding + CGFloat(index / columns) * Metrics.cell.height,
               width: Metrics.cell.width, height: Metrics.cell.height)
    }

    private func text(_ string: String, size: CGFloat, alpha: CGFloat, scale: CGFloat, frame: CGRect) -> CATextLayer {
        let layer = CATextLayer()
        layer.string = string
        layer.font = NSFont.systemFont(ofSize: size, weight: .medium)
        layer.fontSize = size
        layer.foregroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
        layer.alignmentMode = .center
        layer.truncationMode = .middle
        layer.contentsScale = scale
        layer.frame = frame
        return layer
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) {
            NSBezierPath(roundedRect: $0, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Takes the keyboard without activating Hopdeck, so the app you were in stays in front.
private final class SwitcherPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    var onModifiers: (() -> Void)?
    var onMouse: ((NSEvent) -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 140),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { true }

    // ⌃⌘ is held down, so keys arrive as key equivalents and a left click looks
    // like a control-click. Reading raw events here avoids both conversions.
    override func performKeyEquivalent(with event: NSEvent) -> Bool { onKey?(event) ?? false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown: _ = onKey?(event)
        case .flagsChanged: onModifiers?()
        case .mouseMoved, .leftMouseUp, .rightMouseDown: onMouse?(event)
        case .leftMouseDown: break
        default: super.sendEvent(event)
        }
    }
}
