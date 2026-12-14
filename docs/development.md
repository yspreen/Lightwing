# Developing Lightwing

## Build from source

You'll need macOS 14 or later and Swift 5.10 or later. To build a copy for your own Mac, run the following in Terminal.

```sh
git clone https://github.com/yspreen/Lightwing.git
cd Lightwing
LIGHTWING_SIGN_IDENTITY=- ./scripts/build.sh
open dist
```

This command uses an ad hoc signature. Drag **Lightwing.app** into Applications and open it. If another window manager uses the same shortcuts, quit it and choose **Retry Shortcuts** in Lightwing’s menu.

## Signing

Run `swift test` to check the window layouts, pair membership, focus history and agent exclusions. The build script signs and verifies `dist/Lightwing.app`. It leaves the installed app alone.

For repeated builds, use the same signing identity so macOS can recognize the app when it checks Accessibility access. List the identities in your keychain and copy a name into the second command.

```sh
security find-identity -v -p codesigning
LIGHTWING_SIGN_IDENTITY="Your signing identity" ./scripts/build.sh
```

The script also accepts `CODESIGN_IDENTITY`. If neither variable is set, it looks for `rcodesign` on your path or in `~/.cargo/bin`. It reads the certificate at `~/Library/Application Support/RustComputerUse/signing/release.p12` and the password at `release.p12.password` in the same directory. Set `SIGNING_P12` to use another path. Keep both files outside the repository.

If you change identities, you may need to grant Accessibility access again. Use `open -a Lightwing --args --setup` when launching the installed app to open the permissions window.

## Publishing updates

Tag stable releases as `vMAJOR.MINOR.PATCH` and upload `Lightwing.zip` with `Lightwing.app` at the archive root. Match the tag to `CFBundleShortVersionString` and set `LSMinimumSystemVersion` to the actual deployment target. Use the same release certificate for each build. A certificate change requires a planned migration.

The updater checks the 100 most recent releases and skips drafts and prereleases. It verifies the GitHub asset digest, the pinned signing certificate, bundle identity and version before checking the Mac's architecture and OS version. It stops on verification errors. Only builds signed with the release certificate can update themselves.

## Optional Rust Computer Use integration

Lightwing works without the Rust service. If you have the separate Rust Computer Use checkout, you can build the service and test its connection to Lightwing. The scripts expect the checkout at `../rea/rust-computer-use`. Set `RUST_COMPUTER_USE_PATH` to override it. The build uses the locked dependencies in your local Cargo cache.

```sh
./scripts/build-rust.sh
./scripts/test-bridge.sh
```

The second bundle, `dist/Rust Computer Use.app`, is a separate local test build. It shares the existing Rust service’s bundle ID and socket. An MCP client can reconnect to the already-running old service even when pointed at a different bundle. Wait for existing sessions to end before testing the new service. Keep the old installation available for rollback.

## How the agent integration works

- The Rust service reserves a new Safari window with a file lock before issuing ⌘N. It records PID and window number atomically in the existing `~/Library/Application Support/RustComputerUse/agent-windows` file. Lightwing skips Safari while creation is in flight and reads the manifest on startup and on demand. Session names, handles, retained elements, browser state and expiry stay in Rust.
- A per-login CFMessagePort named `local.lightwing.agents.v1` carries an exact PID and window number. Lightwing verifies ownership and stacking before replying. Only live registered Safari windows are eligible for agent ordering. Lightwing fits agent windows inside the configured padding on their current display. If only a split pair covers the display, it uses the wider tile to avoid the center gap. An uncovered desktop can still show agent windows.
- When ordering needs repair, Lightwing preflights an overlapping front prefix of at most eight personal windows. It issues bounded AX raises in reverse stacking order and checks the result, app focus and relative order. It never activates another app to repair stacking. An ambiguous order, unsupported window, failed AX action or mismatch fails registration. Rust keeps the window in the exclusion list so a retry does not adopt it as personal. In this path no global AeroSpace disable or hidden-workspace move occurs.
- The implementation uses the private `_AXUIElementGetWindow` symbol to associate Accessibility objects with WindowServer IDs. Check this private API on each new macOS release.

## Testing with real windows

The Swift tests cover geometry, exact pair membership, recency, agent exclusions, locking and stack planning. The bridge test checks both accepted and rejected requests from the real Rust client against an isolated Swift port. To check Accessibility stacking, run `./scripts/test-bridge.sh --check-order` in a dedicated test login. The helper creates three near-transparent nonactivating panels, performs a reversible frame change and checks ordering and foreground identity. This probe has shown that an accepted AXRaise may leave background panels in the same order. An unrepaired stack returns a failure, and this probe alone cannot certify Safari.

The following checks cover live behavior with the signed apps and granted permissions. The Rust service upgrade is separate from installing Lightwing.

- Open two named Netscape sessions and a personal Safari window. Verify page navigation, screenshots, clicks beneath a covering window, typing, scrolling, session isolation, Safari activation, focused-window protection and the ten-minute cleanup. Repeat after restarting Lightwing. A failed acknowledgement must leave the window excluded. Check that personal tabs and clicks never change during background operations.
- With only agent Safari windows, ⌥A should open a separate personal window in the first configured browser. Safari’s unmodified ⌘N menu command requests a new window without navigating an agent tab. If the command is unavailable the request fails.
- Pair one Chrome window with Spotify, cover both with an editor, then click Spotify in the Dock. Confirm Chrome returns alongside it and typing still goes to Spotify. Repeat from Chrome via ⌘Tab. With a different Chrome window selected, Spotify should stay behind the editor. Repeat with rapid app switching and a named Netscape session.
- Verify two windows in one editor, two browsers, same-app and cross-app pairs, Escape and focus-loss cancellation, minimum sizes, multiple monitors, separate Spaces and closing each side of a pair. Test quick focus changes during slow application launch.
- During an Xcode build, time 30 warm switches and check unrelated window frames. Record idle CPU and frame writes over 60 seconds. No production performance numbers are claimed by the isolated tests.
