# Claude Permission Inspector

A small macOS app that lists the privacy permissions (TCC) and notification
settings granted to `Claude.app` (Claude desktop) and `claude.app` (Claude Code).
Each row has a button that opens the matching page in System Settings and a
category (Files & Folders, Device Control and Data Access, Media & Recording, …).

Per-user privacy grants of bundle-identified apps also have a reset button
that runs `tccutil reset`: the app asks again next time (it is reset, not
denied). With "Show denied", denied, undecided and expired entries are shown
too, and the per-user ones get a trash button that removes the entry the same
way. System-scope, path-based and notification rows have no reset button.

## macOS 27 (Golden Gate)

macOS 27 moved the per-user permission database to a place no app can read,
even with Full Disk Access. The app then shows two sections:

- **Stored grants**: system-wide grants (Accessibility, Screen Recording,
  Input Monitoring, Full Disk Access, …), per-target grants and expired
  grants, plus notification settings.
- **Recent decisions (log)**: the latest decision macOS logged per app and
  permission in the last 3 days (in practice: since the last restart). A
  permission Claude didn't use in that time doesn't appear. Reading the log
  takes about 20 seconds.

In the log section, the Status column is compared with the stored grants:

- Grey, struck-through "allowed": allowed when last requested, but denied or
  removed since. The tooltip says what changed. Shown only with "Show denied".
- Green "allowed" with a filled icon: still allowed, or allowed since the
  logged decision.
- Green "allowed" with an outline icon: allowed when last requested; whether
  it still is can't be checked (e.g. per-user permissions).

"Copy" always lists the status as logged.

Note that Claude Code run in Terminal uses Terminal's permissions, not its own.

On macOS 14–26 the app reads both databases and shows one list.

## Build

Double-click `Ω build Claude Permission Inspector.command`, or:

```bash
./build.sh
open "build/Claude Permission Inspector.app"
```

Requires macOS 14+ and the Xcode Command Line Tools.

## Full Disk Access

The system permission database is protected, so the app needs Full Disk Access
(System Settings › Privacy & Security › Full Disk Access). Granting it to this
app avoids granting it to your terminal.

`build.sh` signs with the self-signed identity "Claude Permission Inspector
Local Signing" if it is in your login keychain, so the grant survives
rebuilds. Without it the build is ad-hoc signed: then remove the app from the
Full Disk Access list and add it again after each rebuild.

## Diagnostics

```bash
open -W "build/Claude Permission Inspector.app" --args --diagnose ~/Desktop/tcc-report.txt
```

writes a report of which permission sources the app can read on this Mac.
