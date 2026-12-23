// Lists macOS privacy permissions (TCC + notifications) granted to Claude.app / claude.app.
//
// Reads:
//   ~/Library/Application Support/com.apple.TCC/TCC.db   (per-user grants, macOS 14-26)
//   /Library/Application Support/com.apple.TCC/TCC.db    (system-wide grants)
//   ~/Library/Preferences/com.apple.ncprefs.plist        (notifications)
//   the unified log (recent TCC decisions; see LogSource.swift)
//
// The TCC databases are SIP-protected: this app needs Full Disk Access.
// macOS 27 moved the per-user database out of reach even with Full Disk
// Access, so there per-user grants come only from the log.

import AppKit
import SQLite3
import SwiftUI

// MARK: - Model

struct Entry: Identifiable, Hashable {
    let id = UUID()
    let scope: String
    let client: String
    let clientIsPath: Bool
    let service: String
    let permission: String
    let status: String
    let reason: String?
    let target: String?
    let modified: Date?
    var fromLog = false
}

func permissionName(_ service: String) -> String {
    serviceNames[service] ?? service.replacingOccurrences(of: "kTCCService", with: "")
}

func entryOrder(_ a: Entry, _ b: Entry) -> Bool {
    (a.client, category(of: a.service), a.status == "allowed" ? 0 : 1, a.permission)
        < (b.client, category(of: b.service), b.status == "allowed" ? 0 : 1, b.permission)
}

let serviceNames: [String: String] = [
    "kTCCServiceAccessibility": "Accessibility",
    "kTCCServiceAccessibilityPerTarget": "Accessibility (per target app)",
    "kTCCServiceAddressBook": "Contacts",
    "kTCCServiceAppleEvents": "Automation (Apple Events)",
    "kTCCServiceAudioCapture": "System Audio Recording",
    "kTCCServiceBluetoothAlways": "Bluetooth",
    "kTCCServiceCalendar": "Calendars",
    "kTCCServiceCamera": "Camera",
    "kTCCServiceDeveloperTool": "Developer Tools",
    "kTCCServiceEndpointSecurityClient": "Endpoint Security",
    "kTCCServiceFileProviderDomain": "File Provider",
    "kTCCServiceFileProviderPresence": "File Provider Presence",
    "kTCCServiceFocusStatus": "Focus Status",
    "kTCCServiceExternalCameraMedia": "Files on Cameras & External Storage",
    "kTCCServiceListenEvent": "Input Monitoring",
    "kTCCServiceListenEventPerTarget": "Input Monitoring (per target app)",
    "kTCCServiceLiverpool": "Location (Liverpool)",
    "kTCCServiceMediaLibrary": "Media & Apple Music",
    "kTCCServiceMicrophone": "Microphone",
    "kTCCServiceMotion": "Motion & Fitness",
    "kTCCServicePhotos": "Photos",
    "kTCCServicePhotosAdd": "Photos (Add Only)",
    "kTCCServicePostEvent": "Accessibility (Post Events)",
    "kTCCServicePostEventPerTarget": "Accessibility (Post Events, per target app)",
    "kTCCServiceReminders": "Reminders",
    "kTCCServiceRemoteDesktop": "Remote Desktop",
    "kTCCServiceScreenCapture": "Screen & System Audio Recording",
    "kTCCServiceSpeechRecognition": "Speech Recognition",
    "kTCCServiceSystemPolicyAllFiles": "Full Disk Access",
    "kTCCServiceSystemPolicyAppBundles": "App Management",
    "kTCCServiceSystemPolicyAppData": "App Data (other apps' containers)",
    "kTCCServiceSystemPolicyAppDataDetailed": "App Data (other apps' Application Support)",
    "kTCCServiceSystemPolicyDesktopFolder": "Files: Desktop Folder",
    "kTCCServiceSystemPolicyDeveloperFiles": "Files: Developer Files",
    "kTCCServiceSystemPolicyDocumentsFolder": "Files: Documents Folder",
    "kTCCServiceSystemPolicyDownloadsFolder": "Files: Downloads Folder",
    "kTCCServiceSystemPolicyNetworkVolumes": "Files: Network Volumes",
    "kTCCServiceSystemPolicyPrivateFolders": "Files: Private Folders",
    "kTCCServiceSystemPolicyRemovableVolumes": "Files: Removable Volumes",
    "kTCCServiceSystemPolicySysAdminFiles": "Files: System Admin Files",
    "kTCCServiceUbiquity": "iCloud",
    "kTCCServiceUserTracking": "Tracking",
    "kTCCServiceVirtualMachineNetworking": "Virtual Machine Networking",
    "kTCCServiceWebBrowserPublicKeyCredential": "Passkeys (Web Browser)",
]

// Category column. Approximates the grouping of System Settings › Privacy &
// Security in macOS 27 ("Device Control and Data Access" collects the services
// that let an app read or drive other apps and input).
let serviceCategories: [String: String] = {
    let groups: [String: [String]] = [
        "Device Control and Data Access": [
            "Accessibility", "AccessibilityPerTarget", "PostEvent", "PostEventPerTarget", "ListenEvent",
            "ListenEventPerTarget", "AppleEvents", "ScreenCapture", "RemoteDesktop", "SystemPolicyAllFiles",
        ],
        "Files & Folders": [
            "SystemPolicyDesktopFolder", "SystemPolicyDocumentsFolder",
            "SystemPolicyDownloadsFolder", "SystemPolicyNetworkVolumes", "SystemPolicyRemovableVolumes",
            "SystemPolicyDeveloperFiles", "SystemPolicySysAdminFiles", "SystemPolicyPrivateFolders",
            "SystemPolicyAppData", "SystemPolicyAppDataDetailed", "FileProviderDomain", "FileProviderPresence",
            "ExternalCameraMedia", "Ubiquity",
        ],
        "Media & Recording": [
            "Camera", "Microphone", "AudioCapture", "SpeechRecognition", "MediaLibrary", "Photos", "PhotosAdd",
        ],
        "Personal Data": [
            "AddressBook", "Calendar", "Reminders", "FocusStatus", "Liverpool", "Motion", "UserTracking",
        ],
        "System & Developer": [
            "SystemPolicyAppBundles", "DeveloperTool", "EndpointSecurityClient", "VirtualMachineNetworking",
            "BluetoothAlways", "WebBrowserPublicKeyCredential",
        ],
    ]
    var map: [String: String] = [:]
    for (category, services) in groups { for s in services { map["kTCCService" + s] = category } }
    return map
}()

func category(of service: String) -> String {
    service == "Notifications" ? "Notifications" : serviceCategories[service] ?? "Other"
}

// Anchors of the Privacy & Security pane in System Settings, keyed by TCC service.
let privacyAnchors: [String: String] = [
    "kTCCServiceAccessibility": "Privacy_Accessibility",
    "kTCCServiceAccessibilityPerTarget": "Privacy_Accessibility",
    "kTCCServicePostEvent": "Privacy_Accessibility",
    "kTCCServicePostEventPerTarget": "Privacy_Accessibility",
    "kTCCServiceListenEventPerTarget": "Privacy_ListenEvent",
    "kTCCServiceAudioCapture": "Privacy_AudioCapture",
    "kTCCServiceExternalCameraMedia": "Privacy_FilesAndFolders",
    "kTCCServiceSystemPolicyPrivateFolders": "Privacy_FilesAndFolders",
    "kTCCServiceSystemPolicyAppDataDetailed": "Privacy_FilesAndFolders",
    "kTCCServiceAddressBook": "Privacy_Contacts",
    "kTCCServiceAppleEvents": "Privacy_Automation",
    "kTCCServiceBluetoothAlways": "Privacy_Bluetooth",
    "kTCCServiceCalendar": "Privacy_Calendars",
    "kTCCServiceCamera": "Privacy_Camera",
    "kTCCServiceDeveloperTool": "Privacy_DevTools",
    "kTCCServiceFocusStatus": "Privacy_Focus",
    "kTCCServiceListenEvent": "Privacy_ListenEvent",
    "kTCCServiceLiverpool": "Privacy_LocationServices",
    "kTCCServiceMediaLibrary": "Privacy_Media",
    "kTCCServiceMicrophone": "Privacy_Microphone",
    "kTCCServiceMotion": "Privacy_Motion",
    "kTCCServicePhotos": "Privacy_Photos",
    "kTCCServicePhotosAdd": "Privacy_Photos",
    "kTCCServiceReminders": "Privacy_Reminders",
    "kTCCServiceRemoteDesktop": "Privacy_RemoteDesktop",
    "kTCCServiceScreenCapture": "Privacy_ScreenCapture",
    "kTCCServiceSpeechRecognition": "Privacy_SpeechRecognition",
    "kTCCServiceSystemPolicyAppBundles": "Privacy_AppBundles",
    "kTCCServiceSystemPolicyAppData": "Privacy_AppContainer",
    "kTCCServiceSystemPolicyDesktopFolder": "Privacy_FilesAndFolders",
    "kTCCServiceSystemPolicyDocumentsFolder": "Privacy_FilesAndFolders",
    "kTCCServiceSystemPolicyDownloadsFolder": "Privacy_FilesAndFolders",
    "kTCCServiceSystemPolicyNetworkVolumes": "Privacy_FilesAndFolders",
    "kTCCServiceSystemPolicyRemovableVolumes": "Privacy_FilesAndFolders",
    "kTCCServiceSystemPolicyDeveloperFiles": "Privacy_FilesAndFolders",
    "kTCCServiceSystemPolicySysAdminFiles": "Privacy_FilesAndFolders",
    "kTCCServiceUserTracking": "Privacy_Advertising",
    "kTCCServiceWebBrowserPublicKeyCredential": "Privacy_PasskeyAccess",
]

let privacyPane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"

/// System Settings URL for an entry; services without a working anchor open
/// the Privacy & Security overview. Full Disk Access is one of them: on macOS
/// 27.3 `Privacy_AllFiles` lands on Files & Folders, which has no switches.
func settingsURL(for e: Entry) -> URL {
    if e.service == "Notifications" {
        return URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(e.client)")!
    }
    guard let anchor = privacyAnchors[e.service] else { return URL(string: privacyPane)! }
    return URL(string: "\(privacyPane)?\(anchor)")!
}

/// `tccutil` only handles per-user TCC services of bundle-identified clients.
/// System-scope grants need admin rights, path clients can't be named, and
/// notifications aren't in TCC.
func canReset(_ e: Entry) -> Bool {
    e.scope == "user" && !e.clientIsPath && e.service.hasPrefix("kTCCService")
}

/// Runs `tccutil reset <service> <bundle id>`; returns an error message on failure.
func resetPermission(_ e: Entry) -> String? {
    let tccutil = Process()
    tccutil.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
    tccutil.arguments = ["reset", e.service.replacingOccurrences(of: "kTCCService", with: ""), e.client]
    let pipe = Pipe()
    tccutil.standardOutput = pipe
    tccutil.standardError = pipe
    do { try tccutil.run() } catch { return error.localizedDescription }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    tccutil.waitUntilExit()
    guard tccutil.terminationStatus != 0 else { return nil }
    let message = output.trimmingCharacters(in: .whitespacesAndNewlines)
    return message.isEmpty ? "tccutil exited with status \(tccutil.terminationStatus)" : message
}

let authValues: [Int: String] = [0: "denied", 1: "unknown", 2: "allowed", 3: "limited"]

let authReasons: [Int: String] = [
    1: "error", 2: "user consent", 3: "user set", 4: "system set",
    5: "service policy", 6: "MDM policy", 7: "override policy",
    8: "missing usage string", 9: "prompt timeout", 10: "preflight unknown",
    11: "entitled", 12: "app type policy",
]

let notifAllowed = 1 << 25
let notifBits: [(Int, String)] = [
    (1 << 1, "badges"), (1 << 2, "sounds"), (1 << 3, "banners"),
    (1 << 4, "alerts"), (1 << 12, "lock screen"), (1 << 0, "notification center"),
]

// MARK: - Loading

struct Report {
    var apps: [String: String] = [:]  // bundle id -> path
    var entries: [Entry] = []
    var errors: [String] = []
    var userDBReadable = true  // false on macOS 27+: per-user grants come from the log
    var systemDBReadable = false

    func check(_ e: Entry) -> LogCheck { checkLogEntry(e, stored: systemDBReadable ? entries : nil) }
}

let home = FileManager.default.homeDirectoryForCurrentUser.path
let userTCC = home + "/Library/Application Support/com.apple.TCC/TCC.db"
let systemTCC = "/Library/Application Support/com.apple.TCC/TCC.db"
let ncprefs = home + "/Library/Preferences/com.apple.ncprefs.plist"

func installedClaudeApps() -> [String: String] {
    var paths = Set<String>()
    let fm = FileManager.default
    for dir in ["/Applications", home + "/Applications"] {
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? []
        where name.lowercased() == "claude.app" {
            paths.insert(dir + "/" + name)
        }
    }
    let mdfind = Process()
    mdfind.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
    mdfind.arguments = [
        "kMDItemFSName == 'claude.app'c && kMDItemContentType == 'com.apple.application-bundle'"
    ]
    let pipe = Pipe()
    mdfind.standardOutput = pipe
    mdfind.standardError = FileHandle.nullDevice
    if (try? mdfind.run()) != nil {
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        mdfind.waitUntilExit()
        String(decoding: data, as: UTF8.self).split(separator: "\n").forEach { paths.insert(String($0)) }
    }

    var apps: [String: String] = [:]
    for path in paths.sorted() {
        if let bid = Bundle(path: path)?.bundleIdentifier, apps[bid] == nil {
            apps[bid] = path
        }
    }
    return apps
}

func isClaudeClient(_ client: String, isPath: Bool, known: Set<String>) -> Bool {
    if client == Bundle.main.bundleIdentifier { return false }
    let c = client.lowercased()
    if isPath {
        return (c as NSString).lastPathComponent.contains("claude") || c.contains("/claude.app/")
    }
    return known.contains(client) || c.hasPrefix("com.anthropic.") || c.contains("claude")
}

func readTCC(_ path: String, scope: String, known: Set<String>) -> ([Entry], String?) {
    guard FileManager.default.fileExists(atPath: path) else { return ([], "\(path): not found") }
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
        return ([], "\(path): \(String(cString: sqlite3_errmsg(db)))")
    }

    func query(_ sql: String, _ row: (OpaquePointer) -> Void) -> String? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return String(cString: sqlite3_errmsg(db))
        }
        while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
        return nil
    }
    func text(_ s: OpaquePointer, _ i: Int32) -> String? {
        sqlite3_column_text(s, i).map { String(cString: $0) }
    }

    var cols = Set<String>()
    if let err = query("PRAGMA table_info(access)", { cols.insert(text($0, 1) ?? "") }) {
        return ([], "\(path): \(err)")
    }
    if cols.isEmpty { return ([], "\(path): unable to read (no access table visible)") }
    // macOS 11+ uses auth_value; older releases used an 'allowed' boolean.
    let authCol = cols.contains("auth_value") ? "auth_value" : "allowed * 2"
    let reasonCol = cols.contains("auth_reason") ? "auth_reason" : "NULL"
    let indCol = cols.contains("indirect_object_identifier") ? "indirect_object_identifier" : "NULL"

    var entries: [Entry] = []
    let sql = "SELECT service, client, client_type, \(authCol), \(reasonCol), \(indCol), last_modified FROM access"
    let err = query(sql) { s in
        let client = text(s, 1) ?? ""
        let isPath = sqlite3_column_int(s, 2) != 0
        guard isClaudeClient(client, isPath: isPath, known: known) else { return }
        let service = text(s, 0) ?? ""
        let auth = Int(sqlite3_column_int(s, 3))
        let reason = sqlite3_column_type(s, 4) == SQLITE_NULL ? nil : Int(sqlite3_column_int(s, 4))
        let indirect = text(s, 5)
        let modified = sqlite3_column_int64(s, 6)
        entries.append(Entry(
            scope: scope, client: client, clientIsPath: isPath, service: service,
            permission: permissionName(service),
            status: authValues[auth] ?? "\(auth)",
            reason: reason.map { authReasons[$0] ?? "\($0)" },
            target: (indirect == nil || indirect == "UNUSED") ? nil : indirect,
            modified: modified > 0 ? Date(timeIntervalSince1970: TimeInterval(modified)) : nil))
    }
    if let err { return ([], "\(path): \(err)") }

    var tables: [String] = []
    _ = query("SELECT name FROM sqlite_master WHERE type='table'") { tables.append(text($0, 0) ?? "") }

    // Grants that tccd expired (e.g. periodic Screen Recording re-approval).
    if tables.contains("expired") {
        _ = query("SELECT service, client, client_type, last_modified, expired_at FROM expired") { s in
            let client = text(s, 1) ?? ""
            let isPath = sqlite3_column_int(s, 2) != 0
            guard isClaudeClient(client, isPath: isPath, known: known) else { return }
            let service = text(s, 0) ?? ""
            let modified = sqlite3_column_int64(s, 3), expired = sqlite3_column_int64(s, 4)
            entries.append(Entry(
                scope: scope, client: client, clientIsPath: isPath, service: service,
                permission: permissionName(service), status: "expired", reason: nil,
                target: expired > 0 ? "expired \(Date(timeIntervalSince1970: TimeInterval(expired)).formatted(date: .abbreviated, time: .shortened))" : nil,
                modified: modified > 0 ? Date(timeIntervalSince1970: TimeInterval(modified)) : nil))
        }
    }

    // macOS 27 per-target grants (e.g. Accessibility for one target app), one
    // table per service; category is the target, session_expiry an optional limit.
    for table in tables where table.hasPrefix("fine_grained_table_") {
        let sql = "SELECT service, category, client, client_type, auth_value, auth_reason, session_expiry FROM \"\(table)\""
        _ = query(sql) { s in
            let client = text(s, 2) ?? ""
            let isPath = sqlite3_column_int(s, 3) != 0
            guard isClaudeClient(client, isPath: isPath, known: known) else { return }
            let service = text(s, 0) ?? ""
            let auth = Int(sqlite3_column_int(s, 4)), reason = Int(sqlite3_column_int(s, 5))
            var detail = "→ \(text(s, 1) ?? "?")"
            if sqlite3_column_type(s, 6) != SQLITE_NULL {
                detail += ", " + sessionExpiryText(sqlite3_column_int64(s, 6))
            }
            entries.append(Entry(
                scope: scope, client: client, clientIsPath: isPath, service: service,
                permission: permissionName(service), status: authValues[auth] ?? "\(auth)",
                reason: authReasons[reason] ?? "\(reason)", target: detail, modified: nil))
        }
    }
    return (entries, nil)
}

/// session_expiry's unit is undocumented: show plausible Unix times as dates, anything else raw.
func sessionExpiryText(_ value: Int64) -> String {
    let date = Date(timeIntervalSince1970: TimeInterval(value))
    if (1_600_000_000...4_000_000_000).contains(value) {
        return "\(date < Date() ? "session ended" : "session until") \(date.formatted(date: .abbreviated, time: .shortened))"
    }
    return "session_expiry \(value)"
}

func readNotifications(known: Set<String>) -> [Entry] {
    guard let data = FileManager.default.contents(atPath: ncprefs),
          let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          let apps = plist["apps"] as? [[String: Any]]
    else { return [] }
    return apps.compactMap { app in
        let bid = app["bundle-id"] as? String ?? ""
        guard isClaudeClient(bid, isPath: false, known: known) else { return nil }
        let flags = app["flags"] as? Int ?? 0
        let allowed = flags & notifAllowed != 0
        let styles = allowed ? notifBits.filter { flags & $0.0 != 0 }.map(\.1) : []
        return Entry(
            scope: "user", client: bid, clientIsPath: false, service: "Notifications",
            permission: "Notifications", status: allowed ? "allowed" : "denied", reason: nil,
            target: styles.isEmpty ? nil : styles.joined(separator: ", "), modified: nil)
    }
}

func loadReport() -> Report {
    var report = Report()
    report.apps = installedClaudeApps()
    let known = Set(report.apps.keys)
    // macOS 27 moved the per-user TCC.db to a SIP-protected container.
    report.userDBReadable = ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27
        || FileManager.default.fileExists(atPath: userTCC)
    var sources = [(systemTCC, "system")]
    if report.userDBReadable { sources.insert((userTCC, "user"), at: 0) }
    for (path, scope) in sources {
        let (entries, err) = readTCC(path, scope: scope, known: known)
        report.entries += entries
        if let err { report.errors.append(err) }
        if path == systemTCC { report.systemDBReadable = err == nil }
    }
    report.entries += readNotifications(known: known)
    report.entries.sort(by: entryOrder)
    return report
}

// MARK: - UI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct ClaudePermInspectorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() { Diagnostics.runIfRequested() }

    var body: some Scene {
        WindowGroup("Claude Permission Inspector") { ContentView() }
            .defaultSize(width: 1100, height: 700)
            .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    @State private var report = Report()
    @State private var log = LogResult()
    @State private var logLoading = false
    @State private var showDenied = false
    @State private var pendingReset: Entry?
    @State private var resetError: String?

    private func shown(_ entries: [Entry]) -> [Entry] {
        showDenied ? entries : entries.filter { $0.status == "allowed" || $0.status == "limited" }
    }

    /// Log entries are filtered by the status they are displayed with.
    private var shownLog: [Entry] {
        showDenied ? log.entries : log.entries.filter {
            switch report.check($0) {
            case .revoked: false
            case .nowAllowed: true
            case .asLogged, .unverifiable: isGranted($0.status)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !report.errors.isEmpty { accessBanner }

            VStack(alignment: .leading, spacing: 2) {
                Text("Installed Claude apps").font(.headline)
                if report.apps.isEmpty {
                    Text("No Claude.app / claude.app bundle found (still checking for leftover grants).")
                        .foregroundStyle(.secondary)
                }
                ForEach(report.apps.sorted(by: { $0.key < $1.key }), id: \.key) { bid, path in
                    Text("\(path)  [\(bid)]").font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
            }

            if report.userDBReadable {
                entryTable(shown(report.entries),
                           empty: showDenied ? "No matching permissions found." : "No granted permissions found. Try “Show denied”.")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        sectionHeader("Stored grants",
                                      "System-wide grants and notifications. macOS 27 keeps per-user grants where no app can read them.")
                        entryTable(shown(report.entries),
                                   empty: showDenied ? "No stored entries found." : "No stored grants found. Try “Show denied”.")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        sectionHeader("Recent decisions (log)", logCaption)
                        entryTable(shownLog, empty: logEmptyText)
                            .overlay { if logLoading { ProgressView("Reading the system log…") } }
                    }
                }
            }
        }
        .padding()
        .frame(minWidth: 900, minHeight: 500)
        .toolbar {
            Toggle("Show denied", isOn: $showDenied)
            Button { copyReport() } label: { Label("Copy", systemImage: "doc.on.doc") }
                .help("Copy the list as text")
            Button { reload() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                .keyboardShortcut("r")
                .disabled(logLoading)
        }
        .onAppear { reload() }
        .alert(
            pendingReset?.status == "denied" ? "Remove denied entry?" : "Reset permission?",
            isPresented: Binding(get: { pendingReset != nil }, set: { if !$0 { pendingReset = nil } }),
            presenting: pendingReset
        ) { e in
            Button(e.status == "denied" ? "Remove" : "Reset", role: .destructive) {
                resetError = resetPermission(e)
                reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: { e in
            Text(resetMessage(e))
        }
        .alert(
            "Couldn’t reset permission",
            isPresented: Binding(get: { resetError != nil }, set: { if !$0 { resetError = nil } }),
            presenting: resetError
        ) { _ in
            Button("OK") {}
        } message: { Text($0) }
    }

    private func reload() {
        report = loadReport()
        guard !report.userDBReadable, !logLoading else { return }
        logLoading = true
        let known = Set(report.apps.keys)
        Task.detached {
            let result = readLogDecisions(known: known)
            // Reading the log takes a while: compare it with grants read after it.
            let current = loadReport()
            await MainActor.run {
                report = current
                log = result
                logLoading = false
            }
        }
    }

    private var logCaption: String {
        var text = "Latest decision per permission that tccd logged in the last \(logLookBack.replacingOccurrences(of: "d", with: " days"))"
        if let since = log.since {
            text += " (the log goes back to \(since.formatted(date: .abbreviated, time: .shortened)))"
        }
        text += ". A permission not requested in that time does not appear."
        if let error = log.error { text += " Error: \(error)" }
        return text
    }

    private var logEmptyText: String {
        if logLoading { return "" }
        return showDenied ? "No logged decisions for Claude apps." : "No logged grants. Try “Show denied”."
    }

    private func sectionHeader(_ title: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.headline)
            Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func entryTable(_ entries: [Entry], empty: String) -> some View {
        Table(entries) {
            TableColumn("") { e in
                Button { NSWorkspace.shared.open(settingsURL(for: e)) } label: {
                    Image(systemName: "gear")
                }
                .buttonStyle(.borderless)
                .help("Show \(e.permission) in System Settings")
            }
            .width(24)
            TableColumn("") { e in
                if canReset(e) {
                    Button { pendingReset = e } label: {
                        Image(systemName: e.status == "allowed" || e.status == "limited" ? "arrow.counterclockwise" : "trash")
                    }
                    .buttonStyle(.borderless)
                    .help(e.status == "allowed" || e.status == "limited"
                        ? "Reset \(e.permission) with tccutil"
                        : "Remove the \(e.status) \(e.permission) entry with tccutil")
                }
            }
            .width(24)
            TableColumn("App") { e in Text(appLabel(e)).help(e.client) }
                .width(min: 140, ideal: 190)
            TableColumn("Category") { e in Text(category(of: e.service)) }
                .width(min: 110, ideal: 170)
            TableColumn("Permission") { e in Text(e.permission).help(e.service) }
                .width(min: 150, ideal: 220)
            TableColumn("Detail") { e in
                Text(e.target.map { e.service == "kTCCServiceAppleEvents" && !e.fromLog ? "→ \($0)" : $0 } ?? "")
            }
            TableColumn("Status") { e in statusCell(e) }
                .width(min: 80, ideal: 90)
            TableColumn("Granted by") { e in Text(grantedBy(e) ?? "") }
                .width(min: 80, ideal: 110)
            TableColumn("Scope") { e in Text(e.scope) }
                .width(min: 50, ideal: 60)
            TableColumn(entries.first?.fromLog == true ? "Last seen" : "Last modified") { e in
                Text(e.modified?.formatted(date: .abbreviated, time: .shortened) ?? "")
            }
            .width(min: 110, ideal: 150)
        }
        .frame(minHeight: 120, maxHeight: .infinity)
        .overlay {
            if entries.isEmpty { Text(empty).foregroundStyle(.secondary) }
        }
    }

    private func resetMessage(_ e: Entry) -> String {
        if e.status != "allowed" && e.status != "limited" {
            var text = "The \(e.status) “\(e.permission)” entry of \(appLabel(e)) will be removed, "
                + "so the app can ask for it again."
            if e.service == "kTCCServiceAppleEvents" {
                text += " All Automation entries of this app are removed, not only the selected one."
            }
            return text
        }
        var text = "\(appLabel(e)) will lose “\(e.permission)” and ask again the next time it needs it. "
            + "This resets the permission; it does not deny it."
        if e.service == "kTCCServiceAppleEvents" {
            text += " All Automation targets of this app are reset, not only the selected one."
        }
        text += " A running app may keep access until it is restarted."
        return text
    }

    private var accessBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(.orange).font(.title2)
            VStack(alignment: .leading, spacing: 6) {
                Text("Can’t read the TCC permission databases").font(.headline)
                Text(report.userDBReadable
                    ? "In Privacy & Security › Full Disk Access, give this app Full Disk Access, then quit and reopen it. Only notification settings are shown until then."
                    : "In Privacy & Security › Full Disk Access, give this app Full Disk Access, then quit and reopen it. Until then, stored system-wide grants are missing; the log section still works.")
                ForEach(report.errors, id: \.self) {
                    Text($0).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Button("Open Privacy & Security Settings…") {
                    NSWorkspace.shared.open(URL(string: privacyPane)!)
                }
                .help("Then choose Full Disk Access. macOS 27.3 has no direct link to that page.")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private func appLabel(_ e: Entry) -> String {
        if let path = report.apps[e.client] {
            let name = (path as NSString).lastPathComponent
            return e.client == "com.anthropic.claude-code" ? "\(name) (Claude Code)" : name
        }
        return e.clientIsPath ? (e.client as NSString).lastPathComponent : e.client
    }

    /// The reason that belongs to the displayed status: the stored grant's if that replaced the logged one.
    private func grantedBy(_ e: Entry) -> String? {
        if e.fromLog, case .nowAllowed(_, let reason) = report.check(e) { return reason }
        return e.reason
    }

    @ViewBuilder private func statusCell(_ e: Entry) -> some View {
        switch e.fromLog ? report.check(e) : .asLogged {
        case .asLogged:
            statusLabel(e.status)
        case .revoked(let change):
            Label { Text(e.status).strikethrough() } icon: { Image(systemName: "checkmark.circle") }
                .foregroundStyle(.secondary)
                .help(change)
                .accessibilityLabel("Was \(e.status). \(change)")
        case .nowAllowed(let date, _):
            statusLabel("allowed")
                .help("Logged as \(e.status); allowed since \(date.formatted(date: .abbreviated, time: .shortened))")
        case .unverifiable:
            Label(e.status, systemImage: "checkmark.circle")
                .foregroundStyle(e.status == "limited" ? .yellow : .green)
                .help("Allowed when last requested. Whether it still is can’t be checked.")
        }
    }

    private func statusLabel(_ status: String) -> some View {
        let (symbol, color): (String, Color) = switch status {
        case "allowed": ("checkmark.circle.fill", .green)
        case "limited": ("circle.lefthalf.filled", .yellow)
        case "denied": ("xmark.circle.fill", .red)
        case "expired": ("clock.badge.xmark", .orange)
        default: ("questionmark.circle", .secondary)
        }
        return Label(status, systemImage: symbol).foregroundStyle(color)
    }

    private func copyReport() {
        var lines = report.apps.sorted(by: { $0.key < $1.key }).map { "\($0.value)  [\($0.key)]" }
        func add(_ entries: [Entry]) {
            for e in shown(entries) {
                var detail = [e.target, e.reason, e.scope].compactMap { $0 }
                if let m = e.modified { detail.append(m.formatted()) }
                lines.append("\(e.client)\t\(category(of: e.service))\t\(e.permission)\t\(e.status)\t\(detail.joined(separator: "; "))")
            }
        }
        add(report.entries)
        if !report.userDBReadable {
            lines.append("-- recent decisions (log)")
            add(log.entries)
        }
        lines += report.errors.map { "error: \($0)" }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
}
