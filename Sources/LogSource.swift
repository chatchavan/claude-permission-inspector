// Recent TCC decisions read from the unified log.
//
// macOS 27 moved the per-user TCC.db behind SIP, out of reach even with Full
// Disk Access, so per-user grants can only be seen as the decisions tccd logs.
// tccd writes several lines per request, tied together by msgID:
//   AUTHREQ_CTX:     msgID=420.1803, function=…, service=kTCCServiceCamera, preflight=yes, …
//   AUTHREQ_SUBJECT: msgID=420.1803, subject=com.anthropic.claudefordesktop,
//   AUTHREQ_RESULT:  msgID=420.1803, authValue=2, authReason=2, …
// The subject is the app the decision is stored for (Claude Code run from
// Terminal counts as Terminal). About half the requests have no SUBJECT line;
// then the subject is taken from AUTHREQ_ATTRIBUTION: the responsible process,
// else the accessing one, else the requesting one.
// msgIDs are only unique within one tccd process, so the key includes its pid.
// The system tccd runs as root (scope "system"); each logged-in user has their
// own (scope "user"). Other users' tccd instances are skipped.

import Foundation

let logLookBack = "3d"
let logTimeout: TimeInterval = 120  // normally takes ~25 s

struct LogResult {
    var entries: [Entry] = []
    var since: Date?  // timestamp of the oldest TCC event the log still holds
    var error: String?
}

func readLogDecisions(tool: String = "/usr/bin/log", timeout: TimeInterval = logTimeout) -> LogResult {
    let log = Process()
    log.executableURL = URL(fileURLWithPath: tool)
    log.arguments = [
        "show", "--last", logLookBack, "--style", "ndjson", "--predicate",
        #"subsystem == "com.apple.TCC" AND (eventMessage BEGINSWITH "AUTHREQ_CTX" OR "#
            + #"eventMessage BEGINSWITH "AUTHREQ_SUBJECT" OR eventMessage BEGINSWITH "AUTHREQ_ATTRIBUTION" OR "#
            + #"eventMessage BEGINSWITH "AUTHREQ_RESULT")"#,
    ]
    let pipe = Pipe()
    log.standardOutput = pipe
    log.standardError = FileHandle.nullDevice
    do { try log.run() } catch { return LogResult(error: "log show: \(error.localizedDescription)") }
    // Killing the tool closes the pipe, which ends the read below.
    let pid = log.processIdentifier
    let watchdog = DispatchWorkItem { kill(pid, SIGKILL) }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    log.waitUntilExit()
    watchdog.cancel()
    if log.terminationReason == .uncaughtSignal {
        return LogResult(error: "Reading the log took more than \(Int(timeout)) seconds. Try Refresh.")
    }
    guard log.terminationStatus == 0 else {
        return LogResult(error: "log show exited with status \(log.terminationStatus)")
    }
    return parseLogDecisions(data, uid: Int(getuid()))
}

struct Request {
    var service: String?
    var subject: String?
    var attributed: String?
    var result: (value: Int, reason: Int)?
    var time: Date?
    var system = false
}

let logTime: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
    return f
}()

func field(_ name: String, in message: Substring) -> Substring? {
    guard let r = message.range(of: name + "=") else { return nil }
    let rest = message[r.upperBound...]
    return rest[..<(rest.firstIndex(of: ",") ?? rest.endIndex)]
}

func parseLogDecisions(_ data: Data, uid: Int) -> LogResult {
    var requests: [String: Request] = [:]
    var since: Date?
    for line in data.split(separator: UInt8(ascii: "\n")) where line.first == UInt8(ascii: "{") {
        guard let d = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              let text = d["eventMessage"] as? String,
              let pid = d["processID"] as? Int, let user = d["userID"] as? Int,
              user == 0 || user == uid,
              case let message = Substring(text), let msgID = field("msgID", in: message)
        else { continue }
        let time = (d["timestamp"] as? String).flatMap(logTime.date(from:))
        if since == nil { since = time }
        let key = "\(pid)/\(msgID)"
        var r = requests[key] ?? Request()
        r.system = user == 0
        if message.hasPrefix("AUTHREQ_CTX") {
            r.service = field("service", in: message).map(String.init)
        } else if message.hasPrefix("AUTHREQ_SUBJECT") {
            r.subject = field("subject", in: message).map(String.init)
        } else if message.hasPrefix("AUTHREQ_ATTRIBUTION") {
            r.attributed = ["responsible", "accessing", "requesting"].lazy
                .compactMap { field("\($0)={TCCDProcess: identifier", in: message) }.first.map(String.init)
        } else if message.hasPrefix("AUTHREQ_RESULT"),
                  let v = field("authValue", in: message).flatMap({ Int($0) }),
                  let why = field("authReason", in: message).flatMap({ Int($0) }) {
            r.result = (v, why)
            r.time = time
        }
        requests[key] = r
    }

    // Latest decision per (scope, client, service).
    var latest: [String: (Request, Int)] = [:]
    for var r in requests.values {
        r.subject = r.subject ?? r.attributed
        guard let service = r.service, let subject = r.subject, r.result != nil, let time = r.time else { continue }
        let key = "\(r.system)|\(subject)|\(service)"
        let count = (latest[key]?.1 ?? 0) + 1
        if let prev = latest[key]?.0.time, prev > time {
            latest[key]?.1 = count
        } else {
            latest[key] = (r, count)
        }
    }
    let entries = latest.values.map { r, count in
        let service = r.service!, subject = r.subject!, result = r.result!
        return Entry(
            scope: r.system ? "system" : "user", client: subject, clientIsPath: subject.hasPrefix("/"),
            service: service, permission: permissionName(service),
            status: authValues[result.value] ?? "\(result.value)",
            reason: authReasons[result.reason] ?? (result.reason == 0 ? nil : "\(result.reason)"),
            target: count > 1 ? "\(count) requests" : nil, modified: r.time, fromLog: true)
    }
    return LogResult(entries: entries.sorted(by: entryOrder), since: since)
}
