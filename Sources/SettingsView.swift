// Settings window: which apps the inspector lists.

import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var dropTargeted = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Apps to inspect").font(.headline)
            Text("Drag apps here from the Finder. Claude apps are found automatically and always included.")
                .font(.caption).foregroundStyle(.secondary)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(sorted(model.report.apps), id: \.key) { row($0.key, $0.value, removable: false) }
                    ForEach(sorted(model.extraApps.filter { model.report.apps[$0.key] == nil }), id: \.key) {
                        row($0.key, $0.value, removable: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(dropTargeted ? Color.accentColor : Color(nsColor: .separatorColor),
                                  lineWidth: dropTargeted ? 3 : 1)
            }

            HStack {
                Button("Add App…") { choose() }
                if let message { Text(message).font(.caption).foregroundStyle(.red) }
            }
        }
        .padding()
        .frame(width: 520, height: 380)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in add(urls) } isTargeted: { dropTargeted = $0 }
    }

    private func sorted(_ apps: [String: String]) -> [(key: String, value: String)] {
        apps.sorted { ($0.value as NSString).lastPathComponent.lowercased() < ($1.value as NSString).lastPathComponent.lowercased() }
    }

    private func row(_ id: String, _ path: String, removable: Bool) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text((path as NSString).lastPathComponent)
                Text(id).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if removable {
                Button { model.remove(id) } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help("Remove from the list")
                    .accessibilityLabel("Remove \((path as NSString).lastPathComponent)")
            } else {
                Text("automatic").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .help(path)
    }

    @discardableResult
    private func add(_ urls: [URL]) -> Bool {
        let rejected = model.add(urls)
        message = rejected.isEmpty ? nil : "Not an app: \(rejected.joined(separator: ", "))"
        return rejected.count < urls.count
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK { add(panel.urls) }
    }
}
