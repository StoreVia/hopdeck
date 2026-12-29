import AppKit
import Carbon.HIToolbox

/// The overlay shown by the shortcut. The panel and its layers are built when pins change, not
/// when the shortcut is pressed; showing it only orders a finished window in.
final class Switcher {
    private enum Metrics {
        static let cell = CGSize(width: 104, height: 108)
        static let icon: CGFloat = 64
        static let padding: CGFloat = 18
        static let label: CGFloat = 92
        /// The ✕ before the first pin, the same size as one.
        static let close = CGRect(origin: CGPoint(x: padding, y: padding), size: cell)
    }

    private let store: PinStore
    private let actions: PinActions
    private let onEmpty: () -> Void
    private let panel = SwitcherPanel()
    private let highlight = CALayer()
    private let content = FlippedView()

    private var pins: [Pin] = []
    private var frames: [CGRect] = []
    /// Pin indices as they appear on screen, line by line.
    private var lines: [[Int]] = []
    /// Separate lines only: line number to the pins it holds.
    private var sections: [Int: Range<Int>] = [:]
    private var pickedSection: Int?
    /// A pin's index, or `close`.
    private var selected = 0
    private static let close = -1
    private var stale = true
    private var shortcut = Settings.shortcut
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

        let changed = { [unowned self] in
            stale = true
            // Coalesce, and rebuild now so the next press has nothing to do.
            DispatchQueue.main.async { [weak self] in self?.prepare() }
        }
        store.onChange.append(changed)
        Settings.onChange.append(changed)
        prepare()
        warmUp()
    }

    // MARK: Showing

    func press(backwards: Bool) {
        tabHeldSince = ProcessInfo.processInfo.systemUptime
        heldBackwards = backwards
        if panel.isVisible { step(backwards ? -1 : 1) } else { show(backwards: backwards) }
    }

    var isOpen: Bool { panel.isVisible }

    func tabReleased() { tabHeldSince = nil }

    func show(backwards: Bool = false) {
        prepare()
        guard !pins.isEmpty else { return onEmpty() }
        shortcut = Settings.shortcut
        pickedSection = nil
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
        guard panel.isVisible, !NSEvent.modifierFlags.contains(shortcut.hold.flag) else { return }
        commit()
    }

    private func commit() {
        guard pins.indices.contains(selected) else { return hide() }
        let pin = pins[selected]
        hide()
        // Turning a monitor off takes a moment, so let the switcher disappear first.
        if pin.kind == .control { return DispatchQueue.main.async { [actions] in actions.open(pin) } }
        actions.open(pin)
    }

    private func step(_ delta: Int) {
        guard !pins.isEmpty else { return }
        pickedSection = nil
        // The ✕ takes a turn too, between the last pin and the first.
        let stops = pins.count + 1
        select((selected + 1 + delta + stops) % stops - 1)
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
        case kVK_DownArrow: moveLine(1)
        case kVK_UpArrow: moveLine(-1)
        case kVK_ANSI_C:
            guard pins.indices.contains(selected), pins[selected].kind != .control else { return true }
            let pin = pins[selected]
            hide()
            actions.copy(pin)
        // The shortcut's own key, when its other modifiers were let go. Not ⌘⇥: macOS keeps that.
        case Int(shortcut.keyCode): 
            let backwards = event.modifierFlags.contains(.shift) && Int(shortcut.modifiers) & shiftKey == 0
            step(backwards ? -1 : 1)
        default:
            if let digit = Self.digits[Int(event.keyCode)] { number(digit) }
        }
        return true
    }

    /// By key rather than character, so they work with ⇧ held and on every layout.
    private static let digits = [
        kVK_ANSI_1: 1, kVK_ANSI_2: 2, kVK_ANSI_3: 3, kVK_ANSI_4: 4, kVK_ANSI_5: 5,
        kVK_ANSI_6: 6, kVK_ANSI_7: 7, kVK_ANSI_8: 8, kVK_ANSI_9: 9,
        kVK_ANSI_Keypad1: 1, kVK_ANSI_Keypad2: 2, kVK_ANSI_Keypad3: 3, kVK_ANSI_Keypad4: 4, kVK_ANSI_Keypad5: 5,
        kVK_ANSI_Keypad6: 6, kVK_ANSI_Keypad7: 7, kVK_ANSI_Keypad8: 8, kVK_ANSI_Keypad9: 9,
    ]

    private func moveLine(_ delta: Int) {
        pickedSection = nil
        guard let line = lines.firstIndex(where: { $0.contains(selected) }),
              lines.indices.contains(line + delta), let column = lines[line].firstIndex(of: selected) else { return }
        select(lines[line + delta][min(column, lines[line + delta].count - 1)])
    }

    /// One line: the number opens that pin. Separate lines: first the line, then the pin.
    private func number(_ digit: Int) {
        let range: Range<Int>
        if sections.isEmpty {
            range = pins.indices
        } else if let picked = pickedSection, let section = sections[picked] {
            range = section
        } else {
            guard let section = sections[digit] else { return NSSound.beep() }
            pickedSection = digit
            return select(section.lowerBound)
        }
        guard digit <= range.count else { return NSSound.beep() }
        select(range.lowerBound + digit - 1)
        commit()
    }

    private func mouse(_ event: NSEvent) {
        let point = content.convert(event.locationInWindow, from: nil)
        // The whole left side closes, right to the edge, so it needs no aiming.
        let index = point.x < Metrics.close.maxX
            ? Self.close : pins.indices.first { cellFrame($0).contains(point) }
        guard let index else { return }
        switch event.type {
        case .mouseMoved:
            // Ignore a pointer that was simply resting where the panel appeared.
            let now = NSEvent.mouseLocation
            if hypot(now.x - mouseAtShow.x, now.y - mouseAtShow.y) > 3 { select(index) }
        case .leftMouseUp:
            select(index)
            commit()
        case .rightMouseDown where index != Self.close:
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
        let cell = Metrics.cell, padding = Metrics.padding
        let grouped = Settings.layout == .threeLines
        let labelLeft = padding + cell.width
        let left = labelLeft + (grouped ? Metrics.label : 0)
        let widest = max(1, Int((area.width * 0.9 - left - padding) / cell.width))
        let tallest = max(1, Int((area.height * 0.9 - padding * 2) / cell.height))

        pins = []
        frames = []
        lines = []
        sections = [:]
        var badges: [Int] = [], labels: [(Int, Pin.Kind, CGFloat)] = []
        let order = Settings.sections
        let sorted = order.map { store.pins(of: $0) }
        let groups = grouped ? sorted : [sorted.flatMap { $0 }]
        for (number, group) in groups.enumerated() where !group.isEmpty && lines.count < tallest {
            let start = pins.count
            if grouped {
                labels.append((number + 1, order[number], padding + CGFloat(lines.count) * cell.height))
            }
            for (index, pin) in group.enumerated() {
                if index % widest == 0 {
                    guard lines.count < tallest else { break }
                    lines.append([])
                }
                frames.append(CGRect(x: left + CGFloat(index % widest) * cell.width,
                                     y: padding + CGFloat(lines.count - 1) * cell.height,
                                     width: cell.width, height: cell.height))
                lines[lines.count - 1].append(pins.count)
                pins.append(pin)
                badges.append(index + 1)
            }
            if grouped { sections[number + 1] = start..<pins.count }
        }
        guard !pins.isEmpty else { return hide() }
        selected = min(selected, pins.count - 1)
        panel.setContentSize(NSSize(width: frames.map(\.maxX).max()! + padding,
                                    height: frames.map(\.maxY).max()! + padding))
        content.frame = panel.contentView!.bounds

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.layer?.sublayers = nil
        content.layer?.addSublayer(highlight)
        highlight.frame = cellFrame(selected).insetBy(dx: 3, dy: 1)
        let close = Metrics.close
        let tile = CALayer()
        tile.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        tile.cornerRadius = 12
        tile.frame = CGRect(x: close.midX - 26, y: close.minY + 18, width: 52, height: 52)
        content.layer?.addSublayer(tile)
        content.layer?.addSublayer(text("✕", size: 24, alpha: 0.9, scale: scale,
                                        frame: CGRect(x: tile.frame.minX, y: tile.frame.midY - 15, width: 52, height: 30)))
        content.layer?.addSublayer(text("Close", size: 12, alpha: 0.95, scale: scale,
                                        frame: CGRect(x: close.minX + 8, y: close.minY + 82, width: close.width - 16,
                                                      height: 17)))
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
            if badges[index] <= 9 {
                content.layer?.addSublayer(text(
                    String(badges[index]), size: 10, alpha: 0.45, scale: scale,
                    frame: CGRect(x: frame.minX + 6, y: frame.minY + 5, width: 14, height: 13)))
            }
        }
        for (number, kind, y) in labels {
            content.layer?.addSublayer(text("\(number)  \(kind.title)", size: 13, alpha: 0.6, scale: scale,
                                            frame: CGRect(x: labelLeft + 8, y: y + 36, width: Metrics.label - 8,
                                                          height: 18), alignment: .left))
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

    private func cellFrame(_ index: Int) -> CGRect { index == Self.close ? Metrics.close : frames[index] }

    private func text(_ string: String, size: CGFloat, alpha: CGFloat, scale: CGFloat, frame: CGRect,
                      alignment: CATextLayerAlignmentMode = .center) -> CATextLayer {
        let layer = CATextLayer()
        layer.string = string
        layer.font = NSFont.systemFont(ofSize: size, weight: .medium)
        layer.fontSize = size
        layer.foregroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
        layer.alignmentMode = alignment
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

    // Modifiers are held down, so keys arrive as key equivalents and a left click looks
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
