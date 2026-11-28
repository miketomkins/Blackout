# Blackout — Beta

![Status: Beta](https://img.shields.io/badge/status-beta-orange)
![Platform: macOS](https://img.shields.io/badge/platform-macOS-black)

A small macOS menu-bar app for disconnecting and reconnecting external monitors, with memorable names and customizable global shortcuts.

Blackout is built for desks where external monitors are shared between a Mac and another computer, such as a work laptop or PC. Turn a monitor off on the Mac to hand it to the other machine, keep working on your remaining screens, then bring it back with a shortcut — no cables to swap. When Blackout disconnects a monitor, the monitor's auto input select decides whether it shows the other computer; when you reconnect it, Blackout switches it back to the Mac's input over DDC/CI if the monitor supports it. A monitor can also be set to switch inputs directly (see [Switching inputs](#switching-inputs-to-another-computer)).

> **Experimental beta.** Blackout uses a private macOS display API. Keep physical access to your Mac and a way to reconnect your displays while testing. It is not a panel power-off utility and does not aim to reproduce BetterDisplay's full feature set.

## Features

- Disconnect/reconnect an individual monitor from the menu bar. The menu lists monitors by name with a checkmark when they're on and a dash when they're on the other computer; hover over one to see what a click does.
- Rename monitors; names follow their stable display identities.
- Record global shortcuts in Settings, with conflict warnings.
- Identify a monitor from Settings: it's outlined in red with its name.
- Switch a monitor's input to another computer over DDC/CI instead of disconnecting it, so windows stay put.
- Reconnect All, including a reserved global shortcut.
- Protect the last active display and built-in displays.
- Optional Launch at Login through macOS ServiceManagement.
- Remember disconnected monitors across app restarts, and forget monitors that are no longer connected.
- Check for Updates… from the menu: installs a newer release only after you confirm.
- Reconnect displays Blackout disabled when quitting normally (Quit asks for confirmation first). At logout or shutdown Blackout leaves them alone: macOS brings them back at the next login.

### Two-monitor defaults

| Action | Shortcut |
|---|---|
| Toggle Left | Control–Option–L |
| Toggle Right | Control–Option–R |
| Reconnect All | Control–Option–0 |

Open **Settings…** to rename monitors and change shortcuts, then **Save Changes**. To set a shortcut, click it and press the keys you want: a letter or digit with Control, Option or Command (Shift is optional). Esc cancels recording and Delete clears the shortcut. Physical key positions use the US mapping. Control–Option–0 is reserved.

Not sure which row is which screen? Click **Identify** to outline that monitor in red with its name for a couple of seconds. It's available only for monitors that are currently on the desktop.

Monitors Blackout remembers but that aren't connected are listed under **Not connected**, one line each with their name and shortcut. Their shortcuts still count, so a clash with one is flagged and blocks saving. **Forget** removes one, and **Forget All** removes them all after a single confirmation. A forgotten monitor comes back with default settings if it's connected again.

Conflicts are flagged as you record. These are shown in red and block saving: a shortcut used by another monitor, the reserved Control–Option–0, or a standard app shortcut such as ⌘C (Copy), ⌘V or ⌘Z, because a global shortcut would replace it in every app. These are shown in orange and can still be saved: an enabled macOS keyboard shortcut (macOS may catch it first), or another Command-only combination such as ⌘1. A specific app's own custom shortcuts can't be detected.

“Off” removes the display from macOS's active desktop, so windows can move to the remaining display. It does **not** cut electrical power to the panel.

### Switching inputs to another computer

If your monitors are shared with another computer, a shortcut can **switch the monitor's input** instead of disconnecting it. In **Settings…**, set a monitor to **Shortcut switches input**, which shows its **Mac** and **Other** inputs. Check the **Mac** input (detected automatically) and choose the **Other** computer's input from the monitor's own list, then **Save Changes**. The shortcut then sends that monitor to the other computer and back. Your Mac keeps the display, so windows and resolution don't change.

**Reconnect All** (Control–Option–0) also brings every switched monitor back to the Mac, and so does quitting Blackout (except at logout or shutdown). This mode needs a monitor with DDC/CI turned on in its menu. It was tested on Dell U2723QE monitors over DisplayPort and USB-C on an Apple Silicon Mac. Some Mac HDMI ports don't pass DDC. Blackout won't switch a monitor it currently has disconnected: reconnect it first.

**Which mode to pick.** Because the Mac keeps a switched monitor, the pointer still travels across it while it shows the other computer. If you'd rather the pointer skip it, keep **Shortcut disconnects**: most monitors switch to the other live input by themselves when the Mac lets go, and when you reconnect, Blackout switches the monitor back to the Mac's input over DDC. Your windows move to the remaining display while it's away.

## Download and install

Download the Apple Silicon ZIP from [Releases](https://github.com/miketomkins/Blackout/releases). Releases are explicitly marked **pre-release** while Blackout is in beta.

The initial prebuilt beta requires **macOS 26 or later on Apple Silicon**. It was tested on macOS 26.6.2 with two external Dell U2723QE monitors. Other combinations are not validated.

Unzip and move `Blackout.app` into Applications. Open it and look for the monitor icon in the menu bar. Launch at Login is optional and can require macOS approval.

### Updating

Choose **Check for Updates…** from the menu. Blackout never checks by itself. It asks GitHub for the newest published release, including pre-releases, and tells you whether you're up to date. If a newer version exists, it shows the release notes with **Install and Relaunch** or **Later**. Installing:

1. Downloads the release ZIP, its checksum and its signature.
2. Refuses the update unless the signature verifies against the release key built into Blackout, the checksum matches, and the app inside is Blackout at exactly the release's version with an intact code signature.
3. Quits Blackout, which reconnects monitors it turned off and returns switched monitors to the Mac as any Quit does, swaps in the new app and reopens it. Settings and shortcuts are kept.

If anything fails, the installed app is left as it was and Blackout offers the release page instead. It also does that when it can't write to the folder it's in. Versions before the first one with this menu item (1.2.0 and earlier) must be updated by hand once.

The build is **ad-hoc signed, not Developer ID signed or notarized**; macOS may block a downloaded copy. Build from source if you do not want to run the distributed local build. The app's version matches its release tag: version 1.2.0 is `v1.2.0`. The first beta was version 1.0.0, tagged `v1.0.0-beta.1`.

## Build and test

Requires macOS and an installed Swift compiler / Xcode Command Line Tools. No third-party package dependencies are required. The project is a Swift package (`Package.swift`): `BlackoutCore` holds the display backend and settings logic, `Blackout` is the menu-bar app and CLI, and you can open the folder in Xcode. `build.sh` builds the package and wraps the binary in `Blackout.app`. `test.sh` rebuilds, then runs the `CoreChecks` and `BackendChecks` programs and the CLI tests. These are plain programs rather than XCTest targets, so they run with only the Command Line Tools. Code style is checked with swift-format (`.swift-format`); GitHub Actions runs the lint and `test.sh` on every pull request.

```sh
git clone https://github.com/miketomkins/Blackout.git
cd Blackout
bash build.sh
bash test.sh
swift format lint --strict --recursive Sources Tests Package.swift Assets/generate-icon.swift
open build/Blackout.app
```

The build targets the current compiler's host architecture and deployment defaults. Only the macOS 26 Apple Silicon build has been exercised; the Info.plist minimum-version field alone is not evidence of older-OS compatibility.

Tests cover policy, saved settings, simulated hardware failures/reconnects and the real command-line interface. The suite includes real **read-only** native display enumeration and therefore expects an active macOS graphical session with a display. Tests do not disconnect physical monitors. `Tests/BlackoutQA.swift` is a separate manual acceptance helper: its explicit keyboard and Accessibility actions can affect a running app and are not run by `test.sh`.

`BlackoutQA` sits outside the package, so CI typechecks it and framework API drift cannot break it silently. Build it yourself to drive the real app. `displays` is a read-only listing; the other subcommands act for real and need Accessibility permission:

```sh
swiftc -o build/blackout-qa Tests/BlackoutQA.swift
build/blackout-qa displays                                              # JSON display inventory
build/blackout-qa key 37 control option                                 # post a real ⌃⌥L press
build/blackout-qa dump $(pgrep -x Blackout)                             # Accessibility tree of the running app
build/blackout-qa press $(pgrep -x Blackout) "blackout.save"            # press a control by identifier or title
build/blackout-qa set $(pgrep -x Blackout) "monitor.name.UUID" "Studio Right"  # type into a field
```

## Publishing a release (maintainer)

Releases are signed so that Check for Updates… can tell a real release from a tampered one.

1. Once per Mac: `swift run ReleaseTool keygen` creates the Ed25519 signing key in the login keychain and prints its public key, which goes in `UpdateConfig.signingPublicKey`. Back the key up somewhere safe, such as a password manager: `security find-generic-password -s com.miketomkins.Blackout.release-signing -a ed25519 -w`. Without it, future releases can't be signed, and installed copies will refuse unsigned updates.
2. Set the version in `build.sh` and move the CHANGELOG's Unreleased entries under it.
3. `bash release.sh` runs the tests and writes the ZIP, `.sha256` and `.sig` to `dist/`, verifies them as the app will, and prints the `gh release create` command. The tag must be `v` plus the app's version.

To change keys, first ship a release signed with the old key whose `UpdateConfig` holds the new public key.

## Command line

```sh
/Applications/Blackout.app/Contents/MacOS/Blackout --list
/Applications/Blackout.app/Contents/MacOS/Blackout --diagnostics
/Applications/Blackout.app/Contents/MacOS/Blackout --toggle UUID
/Applications/Blackout.app/Contents/MacOS/Blackout --connect UUID
/Applications/Blackout.app/Contents/MacOS/Blackout --disconnect UUID
/Applications/Blackout.app/Contents/MacOS/Blackout --connect-all
/Applications/Blackout.app/Contents/MacOS/Blackout --inputs
/Applications/Blackout.app/Contents/MacOS/Blackout --check-update
/Applications/Blackout.app/Contents/MacOS/Blackout --show-settings
```

Use the exact UUID from `--list`, not an array index. `--list` and `--diagnostics` are read-only. `--inputs` only asks monitors for their inputs over DDC; it changes nothing on them, and it caches each monitor's input list. `--check-update` asks GitHub for the newest release and installs nothing. Mutating operations are serialized between app and CLI processes. Unknown/incomplete arguments are rejected.

Preferences use the `com.miketomkins.Blackout.preferences` UserDefaults domain. The display-operation lock is in the current user's `Library/Application Support/Blackout` directory. Blackout has no network service, telemetry or runtime dependency on BetterDisplay. It contacts GitHub only when you choose Check for Updates… (or run `--check-update`). Carbon shortcuts do not require Accessibility permission.

## Known beta limitations

- On the tested setup, disconnecting one monitor changed the remaining monitor's logical workspace from 3840×2160 to 1920×1080. Reconnecting restored the previous arrangement. This depended on which monitor was disconnected; exact mode and window-layout preservation are **not guaranteed**.
- Private macOS APIs can change with OS releases. Switch input mode uses Apple Silicon's private DDC interface (as m1ddc and MonitorControl do) and isn't validated right after wake from sleep yet.
- Sleep/wake, physical cable hotplug, other hardware/OS versions and launch after an actual logout/login are not yet validated. Login-item registration and persistence across app restart were tested.
- A disconnected display can lose its live UUID. Reconnect may use its last validated runtime address, rejects a conflicting current identity, and checks that the intended display returns. After a cable/identity change, reconnect the cable normally if Blackout cannot restore it.
- Another display controller was left running during live acceptance. Native operation was verified, but coexistence without interference is not guaranteed.
- An unexpected app termination does not automatically reconnect monitors. Relaunch Blackout and use Reconnect All; normal Quit attempts to restore only its owned-disabled displays.

If a display does not return, try Control–Option–0 or Reconnect All, then reconnect the cable or use an existing display controller. Do not disconnect the remaining active screen.

## Verification of the initial beta

Local verification passed: core assertions, backend assertions, executable CLI tests, bundle signature checks and extracted release-archive checks. Live acceptance exercised both monitors, menu actions, default/custom global shortcuts, saved names, last-display rejection, concurrent requests, app restart after forced termination and reconnect on normal Quit. These are bounded results on one setup, not cross-device reliability certification. That beta predates the project's CI, which now runs lint and the test suite on GitHub's macOS runners.

The implementation is original Swift/AppKit code. Its private display-enable function declaration was cross-checked against [displayplacer](https://github.com/jakehilborn/displayplacer), Header.h blob `f8bf91b07f795d9fa6ed145bab7511a7c2527b69`. No BetterDisplay binary or source is bundled.

Bug reports are welcome via [Issues](https://github.com/miketomkins/Blackout/issues). Include your macOS version, hardware/connection type, symptoms and reproduction steps. Redact display UUIDs, serial numbers and personal paths from diagnostics before posting.

## License

Blackout is open source under the MIT License. See [LICENSE](LICENSE).
