import AppKit

/// Every icon is drawn once into a small bitmap and reused, so showing the
/// switcher never touches the disk or decodes an image.
enum Icons {
    static let pixels = 128
    private static var cache: [UUID: CGImage] = [:]
    private static let directory = PinStore.directory.appendingPathComponent("Icons", isDirectory: true)

    static func image(for pin: Pin) -> CGImage {
        if let hit = cache[pin.id] { return hit }
        let image: CGImage
        if pin.kind == .site {
            image = NSImage(contentsOf: file(pin.id)).map(siteTile) ?? letterTile(pin)
        } else if pin.kind == .control {
            image = controlTile(pin)
        } else {
            let icon = NSWorkspace.shared.icon(forFile: pin.target)
            image = render { icon.draw(in: $0) }
        }
        cache[pin.id] = image
        return image
    }

    static func forget(_ id: UUID) {
        cache[id] = nil
        try? FileManager.default.removeItem(at: file(id))
    }

    /// Asks the website itself for its icon, once, when it is pinned.
    static func fetch(for pin: Pin, done: @escaping () -> Void) {
        guard pin.kind == .site, let page = pin.url, ["http", "https"].contains(page.scheme) else { return }
        DispatchQueue.global(qos: .utility).async {
            for url in candidates(for: page) {
                guard let data = download(url), let image = NSImage(data: data), image.isValid,
                      image.size.width > 0 else { continue }
                DispatchQueue.main.async {
                    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try? data.write(to: file(pin.id), options: .atomic)
                    cache[pin.id] = nil
                    done()
                }
                return
            }
        }
    }

    private static func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString) }

    // MARK: Finding website icons

    private static func candidates(for page: URL) -> [URL] {
        var touch: [URL] = [], plain: [URL] = []
        if let data = download(page) {
            let html = String(decoding: data, as: UTF8.self)
            for tag in matches("<link\\b[^>]*>", in: html) {
                guard let rel = attribute("rel", of: tag)?.lowercased(), rel.contains("icon"),
                      !rel.contains("mask"), let href = attribute("href", of: tag),
                      let url = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"),
                                    relativeTo: page)?.absoluteURL,
                      ["http", "https"].contains(url.scheme) else { continue }
                if rel.contains("apple") { touch.append(url) } else { plain.append(url) }
            }
        }
        let guesses = ["/apple-touch-icon.png", "/favicon.ico"]
            .compactMap { URL(string: $0, relativeTo: page)?.absoluteURL }
        return Array((touch + plain).prefix(4)) + guesses
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private static func attribute(_ name: String, of tag: String) -> String? {
        guard let hit = matches("\\s\(name)\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)", in: tag).first,
              let equals = hit.firstIndex(of: "=") else { return nil }
        return hit[hit.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'"))
    }

    /// Runs the system curl so the networking stack is never loaded into this
    /// long-lived process.
    private static func download(_ url: URL) -> Data? {
        let curl = Process(), output = Pipe()
        curl.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        curl.arguments = ["-q", "-fsSL", "--compressed", "--proto", "=http,https",
                          "--proto-redir", "=http,https", "--max-redirs", "5", "--max-time", "8",
                          "--max-filesize", "4000000", "-A", "Mozilla/5.0 (Macintosh)",
                          "--url", url.absoluteString]
        curl.standardOutput = output
        curl.standardError = FileHandle.nullDevice
        guard (try? curl.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        curl.waitUntilExit()
        return curl.terminationStatus == 0 && !data.isEmpty ? data : nil
    }

    // MARK: Drawing

    private static func render(_ draw: (NSRect) -> Void) -> CGImage {
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                    | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        draw(NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }

    private static func siteTile(_ icon: NSImage) -> CGImage {
        render { bounds in
            let tile = bounds.insetBy(dx: 12, dy: 12)
            NSBezierPath(roundedRect: tile, xRadius: 24, yRadius: 24).addClip()
            NSColor.white.setFill()
            tile.fill()
            let largest = icon.representations.map(\.pixelsWide).max() ?? 0
            icon.draw(in: largest >= 100 ? tile : tile.insetBy(dx: 22, dy: 22))
        }
    }

    /// Blue, or grey for a monitor that is off.
    private static func controlTile(_ pin: Pin) -> CGImage {
        let on = Controls.isLit(pin)
        let style = NSImage.SymbolConfiguration(pointSize: 46, weight: .medium)
            .applying(.init(paletteColors: [.white.withAlphaComponent(on ? 1 : 0.6)]))
        let symbol = NSImage(systemSymbolName: Controls.symbol(pin), accessibilityDescription: nil)?
            .withSymbolConfiguration(style)
        return render { bounds in
            (on ? NSColor(srgbRed: 0.16, green: 0.47, blue: 0.96, alpha: 1) : NSColor(white: 0.36, alpha: 1)).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 12, dy: 12), xRadius: 24, yRadius: 24).fill()
            guard let symbol else { return }
            symbol.draw(in: NSRect(x: bounds.midX - symbol.size.width / 2, y: bounds.midY - symbol.size.height / 2,
                                   width: symbol.size.width, height: symbol.size.height))
        }
    }

    private static func letterTile(_ pin: Pin) -> CGImage {
        let hue = CGFloat(pin.target.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xffff } % 360) / 360
        return render { bounds in
            let tile = bounds.insetBy(dx: 12, dy: 12)
            NSColor(hue: hue, saturation: 0.55, brightness: 0.72, alpha: 1).setFill()
            NSBezierPath(roundedRect: tile, xRadius: 24, yRadius: 24).fill()
            let letter = NSAttributedString(string: String(pin.name.prefix(1)).uppercased(), attributes: [
                .font: NSFont.systemFont(ofSize: 56, weight: .semibold), .foregroundColor: NSColor.white])
            let size = letter.size()
            letter.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
        }
    }
}
