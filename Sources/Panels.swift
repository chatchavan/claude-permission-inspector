// Sorts every permission into one of two panels, so that each appears once
// with its current state:
//   confirmed: read from the system TCC.db (or notification settings)
//   guessed:   only known from the last decision in the log

import Foundation

struct Panels {
    var confirmed: [Entry] = []
    var guessed: [Entry] = []
}

func isGranted(_ status: String) -> Bool { status == "allowed" || status == "limited" }

/// Claude apps (including leftovers of removed ones) and the apps in `apps` (bundle id -> path).
func isTracked(_ e: Entry, apps: [String: String]) -> Bool {
    if apps[e.client] != nil { return true }
    if e.client == Bundle.main.bundleIdentifier { return false }
    let c = e.client.lowercased()
    if e.clientIsPath {
        return (c as NSString).lastPathComponent.contains("claude") || c.contains("/claude.app/")
            || apps.values.contains { e.client.hasPrefix($0 + "/") }
    }
    return c.hasPrefix("com.anthropic.") || c.contains("claude")
}

/// Reasons that come from a stored entry. Entitlements and policies allow
/// access without one, so there a missing entry doesn't mean "not granted".
private let storedReasons = Set([2, 3, 4].compactMap { authReasons[$0] })

/// `systemReadable`: whether `stored` includes the system TCC.db.
func makePanels(stored: [Entry], log: [Entry], systemReadable: Bool) -> Panels {
    func same(_ a: Entry, _ b: Entry) -> Bool {
        a.scope == b.scope && a.client == b.client && a.service == b.service
    }
    // An expired grant is superseded by a current entry.
    var confirmed = stored.filter { e in
        e.status != "expired" || !stored.contains { same($0, e) && $0.status != "expired" }
    }
    var guessed: [Entry] = []

    for e in log {
        guard systemReadable, e.scope == "system" else { guessed.append(e); continue }
        let rows = confirmed.indices.filter { same(confirmed[$0], e) }
        if rows.isEmpty {
            // Accessibility seems to cover these two without an entry of their own:
            // on 27.3 Input Monitoring was logged as allowed after an Accessibility grant.
            let covered = ["kTCCServicePostEvent", "kTCCServiceListenEvent"].contains(e.service)
                && stored.contains {
                    $0.scope == "system" && $0.client == e.client
                        && $0.service == "kTCCServiceAccessibility" && isGranted($0.status)
                }
            if covered || (isGranted(e.status) && !storedReasons.contains(e.reason ?? "")) {
                guessed.append(e)
            } else {
                confirmed.append(Entry(
                    scope: e.scope, client: e.client, clientIsPath: e.clientIsPath, service: e.service,
                    permission: e.permission, status: "not granted", reason: nil, target: nil, modified: nil))
            }
        } else if rows.count == 1, let i = rows.first, !e.service.hasSuffix("PerTarget"),
                  confirmed[i].status != "expired", isGranted(confirmed[i].status) != isGranted(e.status),
                  let changed = confirmed[i].modified, let seen = e.modified,
                  seen.timeIntervalSince(changed) > 1 {
            // e.g. the app's signature no longer matches the stored grant.
            // (Log entries don't name the target of per-target grants.)
            let when = seen.formatted(date: .abbreviated, time: .shortened)
            confirmed[i].warning = isGranted(e.status)
                ? "Stored as \(confirmed[i].status), but macOS allowed the last request (\(when))."
                : "Stored as \(confirmed[i].status), but macOS did not allow the last request (\(when)). "
                    + "Try turning the permission off and on again."
        }
    }
    // The per-user tccd may log a permission that is stored system-wide.
    guessed.removeAll { g in confirmed.contains { $0.client == g.client && $0.service == g.service } }
    return Panels(confirmed: confirmed.sorted(by: entryOrder), guessed: guessed.sorted(by: entryOrder))
}
