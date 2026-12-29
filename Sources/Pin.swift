import Foundation

struct Pin: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case app, folder, site
        /// Something to switch rather than open. Made by `Controls`, never saved.
        case control

        static let allCases: [Kind] = [.app, .folder, .site]

        var title: String {
            switch self {
            case .app: return "Apps"
            case .folder: return "Folders"
            case .site: return "Websites"
            case .control: return "Controls"
            }
        }
    }

    var id = UUID()
    var kind: Kind
    var name: String
    /// A file path for apps and folders, an absolute URL for websites.
    var target: String
    /// Path of the app this pin always opens with. nil means the system default.
    var opener: String?

    var url: URL? {
        kind == .site ? URL(string: target) : URL(fileURLWithPath: target)
    }

    init(fileURL: URL) {
        let url = fileURL.standardizedFileURL
        kind = url.pathExtension.lowercased() == "app" ? .app : .folder
        name = kind == .app ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        target = url.path
    }

    init(control: String, name: String, id: UUID) {
        self.id = id
        self.name = name
        kind = .control
        target = control
    }

    /// Accepts "github.com" as well as a full URL.
    init?(address: String, name: String = "") {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let host = url.host, !host.isEmpty, url.scheme != "file"
        else { return nil }
        kind = .site
        target = url.absoluteString
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = !trimmed.isEmpty ? trimmed : (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
    }
}

final class PinStore {
    static let directory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Hopdeck", isDirectory: true)

    /// Always grouped by kind, in the order the user arranged them.
    private(set) var pins: [Pin] = []
    var onChange: [() -> Void] = []

    private let file: URL?

    /// Pass nil to keep pins in memory only.
    init(file: URL? = PinStore.directory.appendingPathComponent("pins.json")) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        do {
            pins = Self.grouped(try JSONDecoder().decode([Pin].self, from: data))
        } catch {
            // Keep an unreadable file for recovery; the next save would replace it.
            let backup = file.deletingLastPathComponent()
                .appendingPathComponent("pins-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: file, to: backup)
        }
    }

    func pins(of kind: Pin.Kind) -> [Pin] {
        kind == .control ? Controls.pins : pins.filter { $0.kind == kind }
    }

    /// Adds pins, skipping targets that are already pinned. Returns the ones added.
    @discardableResult
    func add(_ new: [Pin]) -> [Pin] {
        var added: [Pin] = []
        for pin in new where !(pins + added).contains(where: { $0.target == pin.target }) {
            added.append(pin)
        }
        if !added.isEmpty { commit(pins + added) }
        return added
    }

    func remove(_ id: UUID) {
        Icons.forget(id)
        commit(pins.filter { $0.id != id })
    }

    func update(_ id: UUID, _ change: (inout Pin) -> Void) {
        var copy = pins
        guard let index = copy.firstIndex(where: { $0.id == id }) else { return }
        change(&copy[index])
        commit(copy)
    }

    /// Moves a pin within its own section. `index` is the gap it was dropped into.
    func move(_ id: UUID, to index: Int) {
        guard let pin = pins.first(where: { $0.id == id }) else { return }
        var section = pins(of: pin.kind)
        let from = section.firstIndex { $0.id == id }!
        section.remove(at: from)
        section.insert(pin, at: min(max(index > from ? index - 1 : index, 0), section.count))
        commit(pins.filter { $0.kind != pin.kind } + section)
    }

    func notify() { onChange.forEach { $0() } }

    private func commit(_ new: [Pin]) {
        pins = Self.grouped(new)
        save()
        notify()
    }

    private func save() {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(pins).write(to: file, options: .atomic)
        } catch {
            NSLog("Hopdeck could not save pins: %@", error.localizedDescription)
        }
    }

    private static func grouped(_ pins: [Pin]) -> [Pin] {
        Pin.Kind.allCases.flatMap { kind in pins.filter { $0.kind == kind } }
    }
}
