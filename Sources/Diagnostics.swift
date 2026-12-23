// Diagnostic mode: `open "build/Claude Permission Inspector.app" --args --diagnose <report path>`
//
// macOS 27 moved the per-user TCC.db and blocks direct access to it. This
// probes every candidate data source from inside the app (so the app's own
// Full Disk Access grant applies) and writes a plain-text report.

import Foundation
import SQLite3

enum Diagnostics {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--diagnose") else { return }
        let path = i + 1 < args.count ? args[i + 1] : NSTemporaryDirectory() + "tcc-diagnose.txt"
        let report = run().joined(separator: "\n") + "\n"
        try? report.write(toFile: path, atomically: true, encoding: .utf8)
        exit(0)
    }

    static func run() -> [String] {
        var out: [String] = []
        let pi = ProcessInfo.processInfo
        out.append("== Environment")
        out.append("macOS \(pi.operatingSystemVersionString)")
        out.append("bundle \(Bundle.main.bundleIdentifier ?? "-") at \(Bundle.main.bundlePath)")

        out.append("\n== Candidate TCC.db paths")
        let fm = FileManager.default
        for p in [userTCC, systemTCC] {
            out.append("\(p): exists=\(fm.fileExists(atPath: p)) readable=\(fm.isReadableFile(atPath: p))")
        }
        for dir in ["/private/var/containers/Data/ProtectedSystem", home + "/Library/Application Support/com.apple.TCC",
                    "/Library/Application Support/com.apple.TCC"] {
            do { out.append("ls \(dir): \(try fm.contentsOfDirectory(atPath: dir))") } catch {
                out.append("ls \(dir): \((error as NSError).localizedDescription)")
            }
        }
        if let found = try? fm.contentsOfDirectory(atPath: "/private/var/containers/Data/ProtectedSystem") {
            for uuid in found {
                let p = "/private/var/containers/Data/ProtectedSystem/\(uuid)/Data/Library/Application Support/com.apple.TCC/TCC.db"
                if fm.fileExists(atPath: p) { out.append("found user DB candidate: \(p)"); out += probeDB(p) }
            }
        }

        out.append("\n== System TCC.db")
        out += probeDB(systemTCC)

        out.append("\n== Private TCC.framework API")
        out += probeAPI()

        out.append("\n== Unified log (last \(logLookBack))")
        let start = Date()
        let log = readLogDecisions()
        out.append(String(format: "took %.1f s, since %@, error %@", Date().timeIntervalSince(start),
                          log.since.map { "\($0)" } ?? "-", log.error ?? "-"))
        let report = loadReport()
        let apps = loadExtraApps().merging(report.apps) { _, claude in claude }
        out.append("apps: \(apps)")
        func dump(_ title: String, _ entries: [Entry]) {
            out.append("\n== \(title)")
            for e in entries {
                out.append("  \(e.scope) | \(e.client) | \(e.permission) | \(e.status) | \(e.reason ?? "-") | \(e.target ?? "") | \(e.modified.map { "\($0)" } ?? "")\(e.warning.map { " | WARNING \($0)" } ?? "")")
            }
        }
        let logged = log.entries.filter { isTracked($0, apps: apps) }
        dump("Raw log decisions", logged)
        let panels = makePanels(stored: report.entries.filter { isTracked($0, apps: apps) }, log: logged,
                                systemReadable: report.systemDBReadable)
        dump("Current permissions", panels.confirmed)
        dump("Likely permissions", panels.guessed)
        return out
    }

    static func probeDB(_ path: String) -> [String] {
        var out: [String] = []
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            return ["open failed: \(String(cString: sqlite3_errmsg(db)))"]
        }
        func rows(_ sql: String) -> [[String]] {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return [["ERROR: \(String(cString: sqlite3_errmsg(db)))"]]
            }
            var result: [[String]] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                result.append((0..<sqlite3_column_count(stmt)).map {
                    sqlite3_column_text(stmt, $0).map { String(cString: $0) } ?? "NULL"
                })
            }
            return result
        }
        out.append("tables: \(rows("SELECT name FROM sqlite_master WHERE type='table'").map { $0.joined() })")
        out.append("schema version: \(rows("SELECT value FROM admin WHERE key='version'"))")
        out.append("access rows: \(rows("SELECT count(*) FROM access"))")
        out.append("services: \(rows("SELECT service, count(*) FROM access GROUP BY service").map { $0.joined(separator: "=") })")
        let claude = "client LIKE '%claude%' OR client LIKE 'com.anthropic.%'"
        for r in rows("SELECT service, client, auth_value, auth_reason, flags, last_modified FROM access WHERE \(claude)") {
            out.append("  claude row: \(r.joined(separator: " | "))")
        }
        for r in rows("SELECT service, client, last_modified, expired_at FROM expired WHERE \(claude)") {
            out.append("  expired row: \(r.joined(separator: " | "))")
        }
        for t in rows("SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'fine_grained_table_%'").map({ $0.joined() }) {
            out.append("\(t): \(rows("SELECT count(*) FROM \"\(t)\""))")
            for r in rows("SELECT service, category, category_type, client, auth_value, auth_reason, session_expiry, typeof(session_expiry), session_boot_uuid, session_version FROM \"\(t)\" LIMIT 5") {
                out.append("  fine-grained row: \(r.joined(separator: " | "))")
            }
        }
        return out
    }

    static func probeAPI() -> [String] {
        guard let h = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_NOW) else {
            return ["dlopen failed"]
        }
        typealias ForService = @convention(c) (CFString) -> Unmanaged<CFArray>?
        typealias ForBundle = @convention(c) (CFBundle) -> Unmanaged<CFArray>?
        var out: [String] = []
        let services = ["kTCCServiceCamera", "kTCCServiceAccessibility", "kTCCServiceSystemPolicyAllFiles",
                        "kTCCServiceAppleEvents", "kTCCServiceScreenCapture", "kTCCServiceAudioCapture"]
        for name in ["TCCAccessCopyInformation", "TCCExpirationCopyInformationForService"] {
            guard let s = dlsym(h, name) else { out.append("\(name): missing"); continue }
            let f = unsafeBitCast(s, to: ForService.self)
            for svc in services {
                let arr = f(svc as CFString)?.takeRetainedValue() as? [[String: Any]]
                let claude = arr?.filter { "\($0)".lowercased().contains("claude") || "\($0)".contains("anthropic") }
                out.append("\(name)(\(svc)): \(arr.map { "\($0.count) entries, \(claude?.count ?? 0) Claude" } ?? "nil")")
                if let first = arr?.first { out.append("  keys: \(first.keys.sorted())") }
            }
        }
        if let s = dlsym(h, "TCCAccessCopyInformationForBundle") {
            let f = unsafeBitCast(s, to: ForBundle.self)
            for (bid, path) in installedClaudeApps() {
                guard let b = CFBundleCreate(nil, URL(fileURLWithPath: path) as CFURL) else { continue }
                let arr = f(b)?.takeRetainedValue() as? [[String: Any]]
                out.append("TCCAccessCopyInformationForBundle(\(bid)): \(arr.map { "\($0.count) entries" } ?? "nil")")
                for e in arr ?? [] { out.append("  \(e)") }
            }
        }
        return out
    }
}
