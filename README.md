# Claude Permission Inspector

A small macOS app that lists the privacy permissions (TCC) and notification
settings of `Claude.app` (Claude desktop), `claude.app` (Claude Code) and any
other app you add. Each row has a button that opens the matching page in
System Settings and a category (Files & Folders, Device Control and Data
Access, Media & Recording, …).

## Choosing apps

Open Settings (⌘, or the toolbar button) and drag apps from the Finder into
the list, or use "Add App…". Claude apps are found automatically and always
included. Terminal is on the list from the start, because Claude Code run in
Terminal uses Terminal's permissions, not its own; you can remove it.

## Resetting

Per-user privacy grants of bundle-identified apps also have a reset button
that runs `tccutil reset`: the app asks again next time (it is reset, not
denied). With "Show denied", denied, undecided and expired entries are shown
too, and the per-user ones get a trash button that removes the entry the same
way. System-scope, path-based and notification rows have no reset button.

## macOS 27 (Golden Gate)

macOS 27 moved the per-user permission database to a place no app can read,
even with Full Disk Access. The app then shows each permission once, in one
of two panels:

- **Current permissions**: system-wide permissions (Accessibility, Screen
  Recording, Full Disk Access, …) and notification settings, as stored by
  macOS. A warning icon means macOS last decided differently from what is
  stored, for example because the app's signature changed.
- **Likely permissions (guessed from the log)**: everything else, with an
  outline icon, from the last decision macOS logged (in practice since the
  last restart). "Last seen" shows how old the guess is. A permission that
  wasn't requested in that time doesn't appear. Reading the log takes about
  25 seconds.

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
