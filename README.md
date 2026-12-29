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

### Prebuilt

Download **Hopdeck.zip** from the [latest release](https://github.com/StoreVia/hopdeck/releases/latest), unzip it and move Hopdeck to Applications. It isn't signed by an Apple developer account, so macOS blocks it the first time: allow Hopdeck in System Settings › Privacy & Security.

## Use

**Pin things.** Press **+** next to Apps, Folders or Websites, or drag them into the window. Drag tiles to rearrange them.

**Switch.** Hold ⌃⌘ and press ⇥. The switcher stays open until you let go of ⌘, so you can release ⌃:

| Key | Does |
| --- | --- |
| ⇥ / ⇧⇥ | Next / previous, with ⌃⌘ held (macOS keeps ⌘⇥ for itself) |
| Arrow keys | Move |
| 1–9 | Open that pin. With separate lines, press the line and then the pin |
| C | Copy the URL or path |
| Release ⌘, Return or click | Open the selected pin |
| Esc, or the ✕ | Close without opening anything |

**Right-click** a pin, in the window or the switcher, to open a folder in Finder, VS Code, Cursor, Zed, Terminal or any other app you have, open a website in a specific browser, or copy its URL. **Default App for This Folder** (or **Default Browser for This Website**) makes that choice permanent for the pin.

**Settings** (the gear, or ⌘,) has:

- the shortcut: 2 to 5 keys, or modifiers alone like ⇧⌘ (hold them for a moment, then tap ⇧ for the next pin)
- a switcher with a single line, or a line each for apps, folders and websites
- which section comes first
- the default app for folders and the default browser for websites
- a monitor switch and a function key switch (see below)
- launch at login

### Controls

Two extras, off until you turn them on in Settings. They get a section of their own after your pins, in the window and the switcher:

- **Monitor switch:** a button for each external monitor. Turning one off disconnects it, as if you had pulled the cable: it goes to sleep and its windows move to the screens still on. The built-in screen is never offered, the last screen can't be turned off, and quitting Hopdeck or restarting brings every monitor back. The idea comes from [Unplug](https://github.com/iltekin/unplug).
- **Function key switch:** swaps the top row between F1–F12 and brightness, sound and the rest, without a trip to System Settings.

## Speed and weight

Measured on an Apple silicon Mac with macOS 27.3:

| | |
| --- | --- |
| Shortcut received to frame submitted | 2–4 ms median, 10 ms worst |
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
