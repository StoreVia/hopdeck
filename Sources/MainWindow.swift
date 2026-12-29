import AppKit

/// The window with everything in one place. Created when opened, freed when closed.
final class MainWindow: NSObject, NSWindowDelegate, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
    let window: NSWindow
    var onClose: (() -> Void)?
    private let store: PinStore
    private let actions: PinActions
    private let grid = PinGrid()
    private var reordering = false
    private let openSettings: () -> Void

    init(store: PinStore, actions: PinActions, openSettings: @escaping () -> Void) {
        self.openSettings = openSettings
        self.store = store
        self.actions = actions
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 560),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: true)
        super.init()
        window.title = "Hopdeck"
        refreshShortcut()
        window.minSize = NSSize(width: 380, height: 320)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Main")

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 104, height: 104)
        layout.minimumInteritemSpacing = 4
        layout.minimumLineSpacing = 4
        layout.sectionInset = NSEdgeInsets(top: 2, left: 16, bottom: 14, right: 16)
        grid.collectionViewLayout = layout
        grid.dataSource = self
        grid.delegate = self
        grid.isSelectable = true
        grid.register(PinCell.self, forItemWithIdentifier: PinCell.id)
        grid.register(SectionHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
                      withIdentifier: SectionHeader.id)
        grid.registerForDraggedTypes([.fileURL, .URL])
        grid.onOpen = { [unowned self] in actions.open(pin(at: $0)) }
        grid.onMove = { [unowned self] in move(from: $0, to: $1) }
        grid.menuFor = { [unowned self] in actions.menu(for: pin(at: $0)) }

        let gear = NSButton(image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")!,
                            target: self, action: #selector(settingsPressed))
        gear.isBordered = false
        gear.toolTip = "Settings"
        gear.frame = NSRect(x: 0, y: 0, width: 36, height: 28)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = gear
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        window.contentView = scroll
        window.initialFirstResponder = grid
    }

    func reload() { if !reordering { grid.reloadData() } }
    func refreshShortcut() {
        let shortcut = Settings.shortcut
        window.subtitle = shortcut.isModifiersOnly
            ? "Hold \(shortcut.text) from anywhere, tap \(shortcut.tapText) for the next pin"
            : "Hold \(shortcut.modifierText) and press \(shortcut.key) from anywhere"
    }

    @objc private func settingsPressed() { openSettings() }

    func windowWillClose(_ notification: Notification) { onClose?() }

    private func pins(in section: Int) -> [Pin] { store.pins(of: Settings.sections[section]) }
    private func pin(at path: IndexPath) -> Pin { pins(in: path.section)[path.item] }

    // MARK: Data

    func numberOfSections(in collectionView: NSCollectionView) -> Int { Settings.sections.count }

    func collectionView(_ view: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        pins(in: section).count
    }

    func collectionView(_ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
        let cell = view.makeItem(withIdentifier: PinCell.id, for: path) as! PinCell
        let pin = pin(at: path)
        cell.show(pin) { [actions] in actions.open(pin) }
        return cell
    }

    func collectionView(_ view: NSCollectionView, viewForSupplementaryElementOfKind kind: String,
                        at path: IndexPath) -> NSView {
        let header = view.makeSupplementaryView(ofKind: kind, withIdentifier: SectionHeader.id,
                                                for: path) as! SectionHeader
        let section = Settings.sections[path.section]
        header.show(section, empty: pins(in: path.section).isEmpty) { [actions] in
            section == .site ? actions.addSite() : actions.addFiles(section)
        }
        return header
    }

    func collectionView(_ view: NSCollectionView, layout: NSCollectionViewLayout,
                        referenceSizeForHeaderInSection section: Int) -> NSSize {
        NSSize(width: view.bounds.width, height: 40)
    }

    // MARK: Arranging and dropping

    private func move(from: IndexPath, to: IndexPath) {
        guard pin(at: from).kind != .control else { return }
        reordering = true
        store.move(pin(at: from).id, to: to.item > from.item ? to.item + 1 : to.item)
        reordering = false
        grid.animator().moveItem(at: from, to: to)
    }

    func collectionView(_ view: NSCollectionView, validateDrop info: NSDraggingInfo,
                        proposedIndexPath path: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        .copy
    }

    /// Anything dropped lands in the section it belongs to.
    func collectionView(_ view: NSCollectionView, acceptDrop info: NSDraggingInfo, indexPath: IndexPath,
                        dropOperation: NSCollectionView.DropOperation) -> Bool {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        store.add(urls.filter(\.isFileURL).map(Pin.init(fileURL:)))
        actions.addSites(urls.filter { !$0.isFileURL }.compactMap { Pin(address: $0.absoluteString) })
        return !urls.isEmpty
    }
}

private final class PinGrid: NSCollectionView {
    var onOpen: ((IndexPath) -> Void)?
    var onMove: ((IndexPath, IndexPath) -> Void)?
    var menuFor: ((IndexPath) -> NSMenu)?

    /// A click opens a pin; dragging it moves it live within its section.
    override func mouseDown(with event: NSEvent) {
        let start = convert(event.locationInWindow, from: nil)
        guard var path = indexPathForItem(at: start) else { return super.mouseDown(with: event) }
        window?.makeFirstResponder(self)
        var dragging = false
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = convert(next.locationInWindow, from: nil)
            let over = indexPathForItem(at: point)
            if next.type == .leftMouseUp {
                if !dragging, over == path { onOpen?(path) }
                return
            }
            dragging = dragging || hypot(point.x - start.x, point.y - start.y) > 5
            guard dragging else { continue }
            autoscroll(with: next)
            if let over, over != path, over.section == path.section {
                onMove?(path, over)
                path = over
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        indexPathForItem(at: convert(event.locationInWindow, from: nil)).flatMap { menuFor?($0) }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36, let path = selectionIndexPaths.first { onOpen?(path) } else { super.keyDown(with: event) }
    }
}

private final class PinCell: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("pin")
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")

    override func loadView() {
        view = HoverView()
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.frame = NSRect(x: 22, y: 34, width: 60, height: 60)
        icon.unregisterDraggedTypes()
        label.frame = NSRect(x: 6, y: 10, width: 92, height: 17)
        label.alignment = .center
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingMiddle
        view.addSubview(icon)
        view.addSubview(label)
    }

    func show(_ pin: Pin, onPress: @escaping () -> Void) {
        (view as? HoverView)?.onPress = onPress
        icon.image = NSImage(cgImage: Icons.image(for: pin), size: NSSize(width: 60, height: 60))
        label.stringValue = pin.name
        view.toolTip = pin.kind == .control ? "\(pin.name): \(Controls.action(pin))" : pin.target
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(pin.name)
    }

    override var isSelected: Bool { didSet { (view as? HoverView)?.selected = isSelected } }
}

private final class HoverView: NSView {
    var onPress: (() -> Void)?
    var selected = false { didSet { needsDisplay = true } }
    private var hovered = false { didSet { needsDisplay = true } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                       owner: self))
        // Replacing the area drops a pending exit event, so look where the pointer is.
        let pointer = window?.mouseLocationOutsideOfEventStream ?? .zero
        hovered = window?.isKeyWindow == true && bounds.contains(convert(pointer, from: nil))
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return onPress != nil
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered || selected else { return }
        NSColor.labelColor.withAlphaComponent(selected ? 0.12 : 0.07).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 12, yRadius: 12).fill()
    }
}

private final class SectionHeader: NSView, NSCollectionViewElement {
    static let id = NSUserInterfaceItemIdentifier("header")
    private let title = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let add = NSButton()
    private var onAdd: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        add.isBordered = false
        add.target = self
        add.action = #selector(addPressed)
        let row = NSStackView(views: [title, add, hint])
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            row.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 4),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ kind: Pin.Kind, empty: Bool, onAdd: @escaping () -> Void) {
        title.stringValue = kind.title
        hint.stringValue = empty ? "Drag \(kind.title.lowercased()) here, or press +" : ""
        add.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: "Add to \(kind.title)")
        add.isHidden = kind == .control
        self.onAdd = onAdd
    }

    /// Lets the click finish drawing before a modal dialog takes over.
    @objc private func addPressed() { perform(#selector(runAdd), with: nil, afterDelay: 0) }
    @objc private func runAdd() { onAdd?() }
}
