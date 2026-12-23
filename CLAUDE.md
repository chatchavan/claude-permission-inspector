# Claude Permission Inspector

A SwiftUI macOS app (no Xcode project) that lists the privacy permissions
(TCC) and notification settings of `Claude.app` (Claude desktop,
`com.anthropic.claudefordesktop`) and `claude.app` (Claude Code,
`com.anthropic.claude-code`) and of apps added in Settings (Terminal by
default), with links to System Settings and a
`tccutil reset` button.

## Build and run

- Double-click `Ω build Claude Permission Inspector.command`, or `./build.sh`
  and `open "build/Claude Permission Inspector.app"`.
- `build.sh` compiles `Sources/*.swift` with `swiftc` (target macOS 14) and
  signs with the self-signed identity **"Claude Permission Inspector Local
  Signing"** from the login keychain (created 2026-12-21, valid 10 years,
  shown as "not trusted", which codesign doesn't mind). Its designated
  requirement is `identifier "local.permission-inspector" and certificate
  leaf = H"235bd3de…"`, which stays the same across rebuilds, so the Full Disk
  Access grant survives them. Without the identity the build falls back to
  ad-hoc signing (requirement = cdhash): then remove the app from the Full
  Disk Access list and add it again after every rebuild. tccd logs
  `Failed to match existing code requirement … kTCCServiceSystemPolicyAllFiles`
  when the grant no longer matches.

## Files

- `Sources/ClaudePermInspector.swift`: model, service labels, categories,
  System Settings anchors, TCC.db and notification readers, UI.
- `Sources/LogSource.swift`: recent TCC decisions from the unified log.
- `Sources/Panels.swift`: which apps are listed (`isTracked`) and which panel
  each permission goes to (`makePanels`).
- `Sources/AppModel.swift`: shared state, background loading, app list
  (UserDefaults key `extraApps`, bundle id -> path).
- `Sources/SettingsView.swift`: Settings window (drag and drop, Add App…).
- `Sources/Diagnostics.swift`: `--diagnose <report path>` launch mode.

## Data sources by macOS version (verified on 27.3, 2026-12-21)

| Source | macOS 14–26 | macOS 27.3 |
|---|---|---|
| `~/Library/Application Support/com.apple.TCC/TCC.db` (per-user grants) | readable with Full Disk Access | **gone**: moved to a SIP-protected container under `/private/var/containers/Data/ProtectedSystem/`, unreadable even with Full Disk Access |
| `/Library/Application Support/com.apple.TCC/TCC.db` (system grants) | readable with Full Disk Access | readable with Full Disk Access (schema version 37) |
| `~/Library/Preferences/com.apple.ncprefs.plist` (notifications) | readable | readable |
| Private `TCCAccessCopyInformation*`, `TCCExpirationCopyInformationForService` | – | nil: needs the private entitlement `com.apple.private.tcc.manager.access.read` |
| `tccutil list` | – | not available here: only on MDM-managed Macs. Local `tccutil` only offers `reset` |
| Unified log (`log show`, subsystem `com.apple.TCC`) | works | works, without Full Disk Access |

So on macOS 27 the app shows two panels: **Current permissions** (system
TCC.db + notifications) and **Likely permissions (guessed from the log)**. The choice is made at runtime
(`Report.userDBReadable`: macOS < 27 or the old user DB exists).

### Log parsing (LogSource.swift)

- tccd writes `AUTHREQ_CTX` (service), `AUTHREQ_SUBJECT` (the client the
  decision is stored for), `AUTHREQ_ATTRIBUTION` and `AUTHREQ_RESULT`
  (authValue, authReason) per request, joined by `msgID`. msgIDs are unique
  only within one tccd process: key on `(processID, msgID)`.
- About half the requests have no `AUTHREQ_SUBJECT`; then take the
  responsible, else accessing, else requesting identifier from
  `AUTHREQ_ATTRIBUTION`.
- The subject is what matters: Claude Code started from Terminal is counted
  as **Terminal**, not as Claude Code.
- The system tccd runs as uid 0 (scope "system"); every logged-in user has
  their own tccd. Skip other users' instances (`userID`).
- Reading 12 h, 1 day or 3 days all take ~20 s and return the same lines:
  these entries in practice only go back to the last boot. So the look-back
  is a fixed 3 days (`logLookBack`) and the log loads in a background task.
- `log show` is killed after 120 s (`logTimeout`) and the panel shows an error.
- Installed Claude apps come from Launch Services
  (`urlsForApplications(withBundleIdentifier:)`), not `mdfind`: that hung
  forever once (2026-12-23) and left the log panel loading. Possibly due to
  the mounted network volume `/Volumes/chat` (unconfirmed).
- `--style ndjson`; some records have no `eventMessage`.

### One row per permission (Panels.swift, decided 2026-12-23)

Users only care about the current state, so each permission appears once: in
the top panel if its state can be confirmed, else in the bottom panel.

- Only system-scope permissions can be confirmed, and only if the system
  TCC.db is readable. Per-user ones are always guesses (outline icons).
- A removed grant usually has **no** row in `access`, not a denied one. A
  logged permission without a row is "not granted" (top panel), unless the
  log says allowed for a reason that needs no row (entitlement, policy): then
  it stays a guess.
- Accessibility seems to cover Input Monitoring without a row: on 27.3 both
  Claude apps went from "not decided" to allowed after their Accessibility
  grants, with no `ListenEvent` row. The same is assumed for Post Events. Without a
  row these two stay guesses while Accessibility is stored as allowed.
- Warning icon: the log has a decision newer than the stored row that
  contradicts it. tccd can deny despite a grant (signature mismatch). Not for
  per-target grants: log lines don't name the target.
- The stored grants are read again after the log, which takes ~25 s.
- All apps' entries are loaded and filtered on display, so changing the app
  list needs no reload.
- authValue 1 is shown as "not decided". "Copy" copies what the window shows.
- `--diagnose` prints the raw log decisions and both panels.

### Other TCC.db tables (system DB, macOS 27)

- `expired`: grants tccd expired. Shown with status "expired".
- `fine_grained_table_kTCCService<Service>PerTarget`: per-target grants.
  `category` = target bundle id (category_type 104), `session_expiry` was
  NULL in the one row seen; its unit is unknown, so values that don't look
  like Unix times are shown raw (`sessionExpiryText`).
- "Ask First / Ask Every Time" (27.3): no matching column found; not shown.

## System Settings links (checked by the user on 27.3)

- Use `x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?<anchor>`
  (the pane id System Settings itself uses). With the old
  `com.apple.preference.security?` id, `Privacy_AllFiles` (Full Disk Access)
  and `Privacy_AppData` fall back to the Privacy & Security overview.
- `Privacy_AllFiles` with the new pane id (which Settings' own links use)
  opens **Files & Folders**. Full Disk Access is still a separate page in
  the Privacy & Security list (user's screenshots, 2026-12-21), but no
  anchor reaches it. Files & Folders now lists every app with its protected
  folders and a "Full Disk Access" badge, without switches. So Full Disk
  Access rows and the banner button open the Privacy & Security overview
  (pane URL without an anchor).
- `Privacy_PasskeyAccess` opens Passkeys Access for Web Browsers.
- `Privacy_Accessibility` opens the page now titled "System & App Protection
  Override" (27.3 rename for apps that aren't assistive tools). The label
  "Accessibility" is kept on purpose.
- `Privacy_AudioCapture` opens Screen & System Audio Recording; "System Audio
  Recording Only" is a section at its bottom.
- `Privacy_AppContainer` and the per-folder anchors (`Privacy_DesktopFolder`,
  …) all open Files & Folders. There is no App Data anchor; tccd's App Data
  notice also points to Files & Folders.
- The full list of anchors System Settings links to is in the strings of
  `/System/Library/ExtensionKit/Extensions/SecurityPrivacyIntentsExtension.appex`.

## Testing without the GUI

- `open -W "build/Claude Permission Inspector.app" --args --diagnose <path>`
  writes a report: candidate DB paths, system DB tables and Claude rows,
  fine-grained rows, private API results, and the parsed log decisions with
  timing. Launch through `open` (not as a child of Claude's shell) so the
  app's own Full Disk Access grant applies.
- Find TCC service names: `strings -a /System/Library/PrivateFrameworks/TCC.framework/Support/tccd | grep -oE 'kTCCService[A-Za-z0-9]+' | sort -u`.
  The framework's `Info.plist` no longer lists services. Prompt texts are in
  `…/TCC.framework/Resources/Localizable.loctable`.

## Known TCC services not implemented (decided 2026-12-21)

Recorded for later; they show with their raw name (prefix dropped) if they
ever appear.

- `kTCCServicePasteboard`: paste from other apps (anchor `Privacy_Pasteboard`).
- `kTCCServiceExternalAIVisibleToSystem`, `kTCCServiceExternalAIProviderBlocked`
  (new in 27): an app's extension for Apple Intelligence & Siri ("Turn On
  '%@' Extension for Apple Intelligence & Siri?"). Relevant if Claude ships
  such an extension.
- `kTCCServiceContactsFull`, `kTCCServiceContactsLimited`: Contacts split
  into full and limited.
- `kTCCServiceVoiceBanking`: seen in the log for the Claude desktop app
  (status unknown).
- **"Autonomous Control"** (unresolved): the Settings extension has strings
  for a page `privacy-autonomous-control` whose request sheet is shared with
  Full Disk Access, but tccd has no service with that name and the Privacy &
  Security list on 27.3 shows no such item: probably unreleased.

The category column (`serviceCategories`) is an approximation of the System
Settings grouping, not taken from macOS. On 27.3 the Privacy & Security list
groups Automation, Full Disk Access, Input Monitoring, Remote Desktop, Screen
& System Audio Recording and System & App Protection Override together; that
group is labelled "Device Control and Data Access" here.
