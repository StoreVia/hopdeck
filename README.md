# Hopdeck

Your apps, folders and websites, pinned in one place and one shortcut away.

![The Hopdeck switcher](docs/switcher.jpg)

Hold **⌃⌘** and press **⇥** anywhere on your Mac. Hopdeck shows the things you pinned, like ⌘⇥ but with only what you chose. Let go to open the selected one.

## Install

Needs macOS 13 or later and Apple's Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/StoreVia/hopdeck.git
cd hopdeck
make install
```

This builds Hopdeck, copies it to `/Applications` and opens it. To have the shortcut ready after a restart, choose **Launch at Login** from the menu bar icon.

## Use

**Pin things.** Press **+** next to Apps, Folders or Websites, or drag them into the window. Drag tiles to rearrange them.

**Switch.** While holding ⌃⌘:

| Key | Does |
| --- | --- |
| ⇥ / ⇧⇥ | Next / previous (hold to keep moving) |
| Arrow keys | Move |
| 1–9 | Open that pin |
| Release, Return or click | Open the selected pin |
| Esc | Cancel |

**Right-click** a pin, in the window or the switcher, to open a folder with VS Code, Cursor, Zed, Terminal or any other app you have. **Always Open With** makes that choice permanent for the pin.

## Speed and weight

Measured on an Apple silicon Mac with macOS 27.3:

| | |
| --- | --- |
| Shortcut received to frame submitted | 2–3 ms median, 10 ms worst |
| CPU time while idle | None measurable over 20 s |
| Memory | About 28 MB |
| App size | 0.7 MB, Apple silicon and Intel |

Run `make bench` to time the switcher on your Mac.

How it stays that way:

- **Nothing polls.** macOS wakes the app when the shortcut is pressed. This also means no Accessibility permission.
- **The switcher is built in advance.** Icons are drawn once and kept as small bitmaps, so the shortcut only reveals a finished window.
- **Plain AppKit**, with no dependencies.

## Privacy

Pins are stored in `~/Library/Application Support/Hopdeck/pins.json`. The only network requests go to a website you pin, once, to get its icon.

## License

[MIT](LICENSE)
