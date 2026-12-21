# Claude Permission Inspector

A small macOS app that lists the privacy permissions (TCC) and notification
settings granted to `Claude.app` (Claude desktop) and `claude.app` (Claude Code).
Each row has a button that opens the matching page in System Settings.
Per-user privacy grants of bundle-identified apps also have a reset button
that runs `tccutil reset`: the app asks again next time (it is reset, not
denied). With "Show denied", denied entries get a trash button that removes
the entry the same way. System-scope, path-based and notification rows have no reset button.

## Build

```bash
./build.sh
open "build/Claude Permission Inspector.app"
```

Requires macOS 14+ and the Xcode Command Line Tools.

## Full Disk Access

The TCC databases are protected, so the app needs Full Disk Access
(System Settings › Privacy & Security › Full Disk Access). Granting it to this
app avoids granting it to your terminal.

The build is ad-hoc signed, so each rebuild changes its signature: remove the
app from the Full Disk Access list and add it again after rebuilding.
