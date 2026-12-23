// State shared by the main window and the Settings window. All apps' entries
// are kept and filtered on display, so changing the app list needs no reload.

import AppKit
import SwiftUI

private let extraAppsKey = "extraApps"

/// Apps the user added in Settings (bundle id -> path); Terminal until changed,
/// because Claude Code started there uses Terminal's permissions.
func loadExtraApps() -> [String: String] {
    UserDefaults.standard.dictionary(forKey: extraAppsKey) as? [String: String]
        ?? ["com.apple.Terminal": "/System/Applications/Utilities/Terminal.app"]
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var report = Report()
    @Published private(set) var log = LogResult()
    @Published private(set) var panels = Panels()
    @Published private(set) var logLoading = false
    @Published private(set) var extraApps = loadExtraApps()
    private var loading = false

    var apps: [String: String] { extraApps.merging(report.apps) { _, claude in claude } }

    func refresh() {
        guard !loading else { return }
        loading = true
        Task.detached {
            let first = loadReport()
            await MainActor.run {
                self.report = first
                self.logLoading = !first.userDBReadable
                self.rebuild()
            }
            if !first.userDBReadable {
                let log = readLogDecisions()
                // Reading the log takes a while: compare it with grants read after it.
                let current = loadReport()
                await MainActor.run {
                    self.report = current
                    self.log = log
                    self.logLoading = false
                    self.rebuild()
                }
            }
            await MainActor.run { self.loading = false }
        }
    }

    private func rebuild() {
        let apps = self.apps
        panels = makePanels(
            stored: report.entries.filter { isTracked($0, apps: apps) },
            log: log.entries.filter { isTracked($0, apps: apps) },
            systemReadable: report.systemDBReadable)
    }

    /// Adds app bundles; returns the names of the items that aren't apps.
    func add(_ urls: [URL]) -> [String] {
        var rejected: [String] = []
        for url in urls {
            if url.pathExtension.lowercased() == "app", let id = Bundle(url: url)?.bundleIdentifier {
                if report.apps[id] == nil { extraApps[id] = url.path }
            } else {
                rejected.append(url.lastPathComponent)
            }
        }
        save()
        return rejected
    }

    func remove(_ id: String) {
        extraApps[id] = nil
        save()
    }

    private func save() {
        UserDefaults.standard.set(extraApps, forKey: extraAppsKey)
        rebuild()
    }
}
