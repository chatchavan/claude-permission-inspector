// Compares logged decisions with the grants stored in the system TCC.db, so
// that the log section doesn't present a revoked permission as allowed.

import Foundation

enum LogCheck: Equatable {
    case asLogged  // agrees with the stored grant, or wasn't allowed in the first place
    case revoked(String)  // logged as allowed, no longer so; the text says what changed
    case nowAllowed(Date, reason: String?)  // logged as not allowed, allowed in the store since then
    case unverifiable  // logged as allowed, but the current state can't be read
}

func isGranted(_ status: String) -> Bool { status == "allowed" || status == "limited" }

/// Reasons that come from a stored entry. Entitlements and policies allow
/// access without one, so there a missing entry doesn't mean "revoked".
private let storedReasons = Set([2, 3, 4].compactMap { authReasons[$0] })

/// `stored`: entries of the system TCC.db, or nil if it couldn't be read.
func checkLogEntry(_ e: Entry, stored: [Entry]?) -> LogCheck {
    let granted = isGranted(e.status)
    let unknown: LogCheck = granted ? .unverifiable : .asLogged
    // Log entries don't name the target app, so per-target grants can't be matched.
    guard e.scope == "system", let stored, !e.service.hasSuffix("PerTarget") else { return unknown }

    func rows(_ service: String) -> [Entry] {
        stored.filter { $0.scope == "system" && $0.client == e.client && $0.service == service }
    }
    let matching = rows(e.service)
    let allowed = matching.first { isGranted($0.status) }

    if !granted {
        // tccd can deny in spite of an older stored grant (e.g. when the app's
        // signature no longer matches it), so only a newer grant counts.
        guard let changed = allowed?.modified, let seen = e.modified, changed > seen else { return .asLogged }
        return .nowAllowed(changed, reason: allowed?.reason)
    }
    if allowed != nil { return .asLogged }
    guard let reason = e.reason, storedReasons.contains(reason) else { return .unverifiable }
    if let row = matching.first(where: { $0.status != "expired" }) {
        let when = row.modified.map { " (changed \($0.formatted(date: .abbreviated, time: .shortened)))" } ?? ""
        return .revoked("Now \(row.status)\(when)")
    }
    if !matching.isEmpty { return .revoked("The stored grant has expired") }
    // Accessibility may cover these two without an entry of their own (unconfirmed).
    if ["kTCCServicePostEvent", "kTCCServiceListenEvent"].contains(e.service),
       rows("kTCCServiceAccessibility").contains(where: { isGranted($0.status) }) {
        return .unverifiable
    }
    return .revoked("No stored grant any more")
}
