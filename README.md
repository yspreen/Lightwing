# Lightwing

A keyboard-driven Swift and AppKit menu bar app for macOS 14 or newer.

## Build

Run these commands from this directory with the Swift toolchain installed.

```sh
swift test
./scripts/build.sh
```

The result is `dist/Lightwing.app`. The release script uses the same persistent certificate as Rust Computer Use, from `~/Library/Application Support/RustComputerUse/signing/release.p12`. It reads the adjacent `.password` file through rcodesign’s password-file option. Keep both files outside the project. Install rcodesign on PATH or in `~/.cargo/bin`. Set `SIGNING_P12` to choose a different certificate file, or `LIGHTWING_SIGN_IDENTITY` or `CODESIGN_IDENTITY` to use a keychain identity. Missing credentials stop the build. Use `LIGHTWING_SIGN_IDENTITY=-` only for an intentional ad hoc build.

The first transition from the former Apple Development identity may require renewing Accessibility access. Lightwing keeps its own bundle ID and permission grant. The build verifies the bundle and leaves the installed app alone.

The integration targets the sibling `../rea/rust-computer-use` checkout. Override it with `RUST_COMPUTER_USE_PATH`. The Rust build uses the locked dependencies from your local Cargo cache.

```sh
./scripts/build-rust.sh
./scripts/test-bridge.sh
```

The second bundle, `dist/Rust Computer Use.app`, is a separate local test build. It shares the existing Rust service’s bundle ID and socket. An MCP client can reconnect to the already-running old service even when pointed at a different bundle. Wait for existing sessions to end before testing the new service. Keep the old installation available for rollback.

## Personal configuration

Lightwing reads `~/.config/lightwing/config.json` at startup. Each entry under `groups` maps a shortcut letter to an ordered list of bundle IDs. The first app is the fallback except for ⌥A, which uses the default browser. Missing groups retain the built-in bindings. The menu saves padding back to this file when it exists. Restart after editing the groups.

On this Mac the config directory and `~/Library/LaunchAgents/local.lightwing.start.plist` link into `~/dotfiles`. The login agent opens `/Applications/Lightwing.app`. After a fresh setup, install the signed app at that path before loading the agent.

## First run and controls

1. Finish active automation sessions and test in a separate macOS login or during a planned cutover. AeroSpace must release the shortcuts and restore its windows for a representative test.
2. Launch the installed copy of Lightwing. Choose **Allow** in the Accessibility card. In System Settings, turn on Lightwing or drag its tile into the list if missing. Shortcuts enable automatically after approval. **Skip** dismisses setup. Reopen it from the bird menu under **Permissions…** or launch the app with `--setup`. Conflicting shortcuts appear in the menu and can be retried after releasing them.
3. Choose **Padding** to set the common inner and outer gap in points. The default is 12. Zero is valid. A new value applies on the next layout command.
4. Configure the test MCP client to use the executable inside the new Rust bundle. The service needs its own Accessibility and Screen Recording permissions. Never replace a live service in the middle of a browser session.

| Shortcut | Action |
|---|---|
| ⌥A | Most recent personal browser window across Chrome, Safari and your default browser |
| ⌥B · ⌥C | T3 Code · Zed, VS Code or Cursor |
| ⌥D · ⌥E | Notion · Messages, WhatsApp, Telegram or Slack |
| ⌥F · ⌥G | Fork · Ghostty |
| ⌥Q · ⌥R | Figma · Gmail web app |
| ⌥V · ⌥W · ⌥X | Spotify · Calendar · Xcode |
| ⌥/ | Choose a partner, cancel selection or unpair |
| ↑ ↓ · Return · Escape | Select a window · Confirm · Cancel |

Clicking a picker row also confirms it. The picker includes standard desktop windows on the current display and Space. A pair belongs to two specific windows. Returning via the letter shortcut of either selected window restores the pair. Clicking a Dock icon, switching with ⌘Tab or focusing a window also reveals its covered partner when macOS focuses an exact pair member. Selecting a different window of the same app leaves its sibling’s pair alone.

Native switching preserves the existing window frames. Lightwing checks the focused window before each raise and skips hidden, minimized, modal, full-screen, agent, other-display and other-Space windows. It makes one attempt per entry into a pair. If an app ignores the raise or focus is ambiguous, use the letter shortcut to restore the layout explicitly.

Lightwing leaves ⌘Tab and ⇧⌘Tab to macOS. The Karabiner profile in dotfiles leaves these shortcuts alone. ⌃Space opens Reminders directly outside Minecraft. The old AeroSpace config and helpers are preserved for reference.

## How the agent integration works

- The Rust service reserves a new Safari window with a file lock before issuing ⌘N. It records PID and window number atomically in the existing `~/Library/Application Support/RustComputerUse/agent-windows` file. Lightwing skips Safari while creation is in flight and reads the manifest on startup and on demand. Session names, handles, retained elements, browser state and expiry stay in Rust.
- A per-login CFMessagePort named `local.lightwing.agents.v1` carries an exact PID and window number. Lightwing verifies ownership and stacking before replying. Only live registered Safari windows are eligible for agent ordering. An agent may remain visible in gaps or on an uncovered desktop.
- When ordering needs repair, Lightwing preflights an overlapping front prefix of at most eight personal windows. It issues bounded AX raises in reverse stacking order and checks the result, app focus and relative order. It never activates another app to repair stacking. An ambiguous order, unsupported window, failed AX action or mismatch fails registration. Rust keeps the window in the exclusion list so a retry does not adopt it as personal. In this path no global AeroSpace disable or hidden-workspace move occurs.
- The implementation uses the private `_AXUIElementGetWindow` symbol to associate Accessibility objects with WindowServer IDs. This is a local build. Compatibility with future OS releases needs verification.

## Verification and migration gate

The Swift tests cover geometry, exact pair membership, recency, agent exclusions, locking and stack planning. The bridge test checks both accepted and rejected requests from the real Rust client against an isolated Swift port. To additionally probe Accessibility stacking, run `./scripts/test-bridge.sh --check-order` in a dedicated test login. The helper creates three near-transparent nonactivating panels, performs a reversible frame change and checks ordering and foreground identity. This probe has shown that an accepted AXRaise may leave background panels in the same order. An unrepaired stack returns a failure, and this probe alone cannot certify Safari.

The following checks cover live behavior with the signed apps and granted permissions. The Rust service upgrade is separate from installing Lightwing.

- Open two named Netscape sessions and a personal Safari window. Verify page navigation, screenshots, clicks beneath a covering window, typing, scrolling, session isolation, Safari activation, focused-window protection and the ten-minute cleanup. Repeat after restarting Lightwing. A failed acknowledgement must leave the window excluded. Check that personal tabs and clicks never change during background operations.
- With only agent Safari windows, ⌥A should open a separate personal window in the default browser. Safari’s unmodified ⌘N menu command requests a new window without navigating an agent tab. If the command is unavailable the request fails.
- Pair one Chrome window with Spotify, cover both with an editor, then click Spotify in the Dock. Confirm Chrome returns alongside it and typing still goes to Spotify. Repeat from Chrome via ⌘Tab. With a different Chrome window selected, Spotify should stay behind the editor. Repeat with rapid app switching and a named Netscape session.
- Verify two windows in one editor, two browsers, same-app and cross-app pairs, Escape and focus-loss cancellation, minimum sizes, multiple monitors, separate Spaces and closing each side of a pair. Test quick focus changes during slow application launch.
- During an Xcode build, time 30 warm switches and check unrelated window frames. Record idle CPU and frame writes over 60 seconds. No production performance numbers are claimed by the isolated tests.
