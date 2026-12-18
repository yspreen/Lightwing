<p align="center">
  <img src="docs/images/lightwing.png" width="108" alt="">
</p>
<h1 align="center">Lightwing</h1>
<p align="center">Switch windows with Option and a letter. Pair two windows with Option and slash.</p>

[Download Lightwing](https://github.com/yspreen/Lightwing/releases/latest/download/Lightwing.zip), unzip it, and drag **Lightwing.app** into Applications. Requires Apple silicon and macOS 14 or later.

<picture>
  <source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="docs/images/bloom-dark.png">
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/bloom-light.png">
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/bloom-dark.gif">
  <img src="docs/images/bloom-light.gif" width="100%" alt="Lightwing pairs Zed with Safari as a flower grows from 11 to 48 petals. After a switch to Terminal, Option-S brings both windows back.">
</picture>

Lightwing is a macOS menu bar app that pairs individual windows. You can keep a Safari preview beside your editor and use another Safari window on its own.

Try the [demo shortcuts](#set-up-your-shortcuts) with Zed, Safari and Terminal open.

1. Press **⌥Z** to focus Zed, then **⌥/** and click the Safari preview to pair them.
2. Press **⌥T** to switch to Terminal. Press **⌥S** to bring Safari and Zed back together.
3. Press **⌥/** again to unpair them. Safari expands to fill the available space.

## Install

For a fresh install in Terminal, run this command.

```sh
f=$(mktemp) && curl -fsSL https://github.com/yspreen/Lightwing/releases/latest/download/Lightwing.zip -o "$f" && ditto -xk "$f" /Applications && rm "$f" && open /Applications/Lightwing.app
```

Lightwing is signed but not notarized by Apple. If macOS blocks the first launch, use **System Settings → Privacy & Security → Open Anyway**.

Click **Allow** in Lightwing, then enable it under **System Settings → Privacy & Security → Accessibility**. You can reopen setup from **Permissions…** in the menu bar.

## Updates

Starting with 1.0.0, Lightwing checks GitHub once a day. Lightwing installs the newest compatible stable release and restarts in the background. You can also choose **Check for Updates…** from the menu bar. Your config stays in place. Restarting clears window pairs.

If you're on 0.3.0, quit Lightwing, [download the latest release](https://github.com/yspreen/Lightwing/releases/latest/download/Lightwing.zip), and replace the app in Applications. Future updates are automatic.

## Set up your shortcuts

On first launch, Lightwing opens `~/.config/lightwing/config.json` in your default editor. The file contains an inactive example. Rename `"example"` to `"config"` and save to try it, or replace the file with your own shortcuts.

Lightwing checks once a second until it reads your first valid config. For later edits, choose **Open Config…** from the menu bar, save your changes, then choose **Reload Config**. If the file has an error, your last working shortcuts stay active.

To use the shortcuts from the demo, replace the contents of `config.json` with this configuration.

```json
{
  "config": {
    "groups": {
      "Z": ["dev.zed.Zed"],
      "S": ["com.apple.Safari"],
      "T": ["com.apple.Terminal"]
    },
    "padding": 12
  }
}
```

Use any uppercase letter A through Z. Lightwing only registers the letters you list. The Shortcuts menu uses the first app's name unless you give the group a title like `"S.title": "Browser"`. To find an app's bundle ID, run `osascript -e 'id of app "Terminal"'` with its name.

## Switch and pair windows

Hold Option and press a configured letter to focus the window you used most recently in that group. If none of the apps are running, Lightwing opens the first one in the list. Press the letter again to go to the next app in the group, which opens if it isn't running. Apps that aren't installed are skipped. To have a repeat press go back to the group's first app instead, add `"A.returnToFirst": true` next to group A.

An unpaired window fills its current display. New windows fill it the first time you focus them, whether or not a shortcut opened them. New native tabs keep the size of the window they came from. To leave an app's windows at the size you choose, list its bundle ID in `"keepWindowSize": ["com.spotify.client"]` next to `"padding"`. Those windows can still be paired, and return to their earlier size when the pair ends. **Padding…** sets the gap around the edges and between paired windows in points. Set it to zero for no gaps.

The **⌥/** picker lists available windows on the same display and Space. Click a window or use the arrow keys and Return. Press Escape to cancel.

**⌘Tab** and the Dock still work as usual. When macOS focuses a paired window, Lightwing tries to bring its partner forward without resizing either window. If the partner stays covered, use the letter shortcut to restore the layout. Pairs last until you unpair them, close either window or quit Lightwing.

## Development

Lightwing uses Swift and AppKit. Run `swift test` for the unit tests. The [developer notes](docs/development.md) cover signing, the optional Rust Computer Use integration and manual tests.
