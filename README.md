<p align="center">
  <img src="docs/images/lightwing.png" width="108" alt="">
</p>
<h1 align="center">Lightwing</h1>
<p align="center">Switch windows with Option and a letter. Pair two windows with Option and slash.</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/pair-dark.svg">
  <img src="docs/images/pair-light.svg" width="100%" alt="A code editor and a browser preview paired side by side on one Mac display.">
</picture>

Lightwing is a menu bar app for macOS. It pairs individual windows, so you can keep a site preview next to your editor even if you have several browser windows open.

In Zed, press **⌥/** and choose the preview. Lightwing puts Zed on the left and the preview on the right. Switch to your other browser window and press **⌥A** to fill the display. Press **⌥C** to bring Zed and the preview back together.

Press **⌥/** again in either window to unpair them. The active window expands to fill the available space on its display.

## Install

You'll need macOS 14 or later and Swift 5.10 or later. To build a copy for your own Mac, run the following in Terminal.

```sh
git clone https://github.com/yspreen/Lightwing.git
cd Lightwing
LIGHTWING_SIGN_IDENTITY=- ./scripts/build.sh
open dist
```

Drag **Lightwing** into Applications and open it. Click **Allow**, then enable Lightwing in **System Settings → Privacy & Security → Accessibility**. You can reopen setup from **Permissions…** in the menu bar.

This build uses an ad hoc signature. If macOS asks for permission again after a rebuild, [use a persistent signing identity](docs/development.md#signing). If another window manager uses the same shortcuts, quit it and choose **Retry Shortcuts** in Lightwing's menu.

## Shortcuts

Hold Option and press a letter to focus the window you used most recently in that group. An unpaired window fills its current display with a 12-point gap around it. You can change the gap under **Padding…** in the menu bar. The change takes effect the next time Lightwing arranges a window. The same value sets the space between paired windows.

| Shortcut | Default apps |
| --- | --- |
| ⌥A | Safari, Chrome and your default browser |
| ⌥B | T3 Code |
| ⌥C | Zed, VS Code and Cursor |
| ⌥D | Notion |
| ⌥E | Messages, WhatsApp, Telegram and Slack |
| ⌥F | Fork |
| ⌥G | Ghostty |
| ⌥Q | Figma |
| ⌥R | Gmail web app |
| ⌥V | Spotify |
| ⌥W | Calendar |
| ⌥X | Xcode |

The **⌥/** picker lists available windows on the same display and Space. Click a window or use the arrow keys and Return. Press Escape to cancel.

**⌘Tab** and the Dock still work as usual. When macOS focuses a paired window, Lightwing tries to bring its partner forward without resizing either window. If the partner stays covered, use the letter shortcut to restore the layout. Pairs last until you unpair them, close either window or quit Lightwing.

## Change the shortcuts

Create `~/.config/lightwing/config.json` to change which apps a letter opens. For example, here's how to use Terminal for **⌥G** and remove the gaps.

```json
{
  "padding": 0,
  "groups": {
    "G": ["com.apple.Terminal"]
  }
}
```

Restart Lightwing after editing the file. Use the uppercase letters in the table and list each app by its bundle ID. Letters you leave out keep their defaults. If no app in the group is running, Lightwing opens the first one. **⌥A** always includes your default browser and opens it as the fallback.

To find a bundle ID, run `osascript -e 'id of app "Terminal"'` with the app's name. The Gmail web app has its own ID on each Mac, so you'll need to set **⌥R** if you use it.

## Development

Lightwing uses Swift and AppKit. Run `swift test` for the unit tests. The [developer notes](docs/development.md) cover signing, the optional Rust Computer Use integration and manual tests.
