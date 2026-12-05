import SwiftUI
import ScourCore

@MainActor @Observable
final class AIModel_VM {
    var models: [AIModel] = []
    var servers: [MCPServer] = []
    var caches: [(name: String, url: URL, size: Int64)] = []
    var checked: Set<String> = []          // model ids and cache paths
    var scanning = false
    var banner: (text: String, error: Bool)?
    var tab: Tab = .models
    enum Tab: String, CaseIterable, Identifiable { case models = "Models", mcp = "MCP Servers"; var id: String { rawValue } }

    var selectedModels: [AIModel] { models.filter { checked.contains($0.id) } }
    var selectedCaches: [URL] { caches.filter { checked.contains($0.url.path) }.map(\.url) }
    var selectedBytes: Int64 { selectedModels.reduce(0) { $0 + $1.size } + caches.filter { checked.contains($0.url.path) }.reduce(0) { $0 + $1.size } }
    var selectedCount: Int { selectedModels.count + selectedCaches.count }
    var totalBytes: Int64 { models.reduce(0) { $0 + $1.size } }

    func scan() {
        guard !scanning else { return }
        scanning = true
        Task {
            let (m, s, c) = await Task.detached(priority: .userInitiated) {
                (AIModelScanner.scan(), MCPScanner.scan(), MCPScanner.runtimeCaches())
            }.value
            models = m; servers = s; caches = c; checked = []; scanning = false
        }
    }

    func removeSelected() {
        let sel = selectedModels, all = models
        let extra = selectedCaches
        let sizes = Dictionary(uniqueKeysWithValues: sel.map { ($0.url, $0.size) })
        scanning = true
        Task {
            let report = await Task.detached {
                Remover.trash(AIModelScanner.removalPlan(selected: sel, all: all) + extra, sizes: sizes)
            }.value
            Usage.shared.record(.aiModels, report)
            banner = (report.summary + (report.failed.first.map { " (\($0.reason))" } ?? ""), !report.failed.isEmpty)
            scanning = false
            scan()
        }
    }

    func remove(_ s: MCPServer) {
        if let err = MCPScanner.remove(s) { banner = (err, true) }
        else { banner = ("Removed “\(s.name)” from \(s.client). A backup was saved next to the config. Restart \(s.client) to apply.", false) }
        servers = MCPScanner.scan()
    }
}

struct AIModelsView: View {
    @Bindable var model: AIModel_VM
    @State private var confirm = false
    @State private var serverToRemove: MCPServer?

    var body: some View {
        VStack(spacing: 0) {
            if let b = model.banner { ResultBanner(text: b.text, isError: b.error) { model.banner = nil } }
            Divider()
            if model.scanning && model.models.isEmpty && model.servers.isEmpty {
                ScanningView(title: "Looking for models…", detail: "Ollama, LM Studio, Hugging Face and more")
            } else if model.tab == .models { modelsList } else { mcpList }
        }
        .pane(subtitle: "Local language models, model caches and MCP servers on this Mac.") {
            ToolbarItemGroup(placement: .primaryAction) {
            Picker("Section", selection: $model.tab) {
                ForEach(AIModel_VM.Tab.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Button { model.scan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                .keyboardShortcut("r").disabled(model.scanning)
            
            }
        }
        .task { if model.models.isEmpty && model.servers.isEmpty { model.scan() } }
        .trashConfirmation(isPresented: $confirm, count: model.selectedCount, bytes: model.selectedBytes,
                           extra: "Quit Ollama or LM Studio first if they are running. Models can be downloaded again later.") {
            model.removeSelected()
        }
        .confirmationDialog("Remove “\(serverToRemove?.name ?? "")”?", isPresented: Binding(get: { serverToRemove != nil }, set: { if !$0 { serverToRemove = nil } }),
                            titleVisibility: .visible) {
            Button("Remove Server", role: .destructive) { if let s = serverToRemove { model.remove(s) }; serverToRemove = nil }
            Button("Cancel", role: .cancel) { serverToRemove = nil }
        } message: { Text("Deletes this entry from \(serverToRemove?.client ?? "the client")’s config. A backup copy is kept.") }
    }

    private var modelsList: some View {
        VStack(spacing: 0) {
            List {
                if model.models.isEmpty && model.caches.isEmpty {
                    ContentUnavailableView("No local models found", systemImage: "cpu",
                                           description: Text("Looked for Ollama, LM Studio, Hugging Face, GPT4All, Jan, Whisper and more."))
                }
                ForEach(AIModel.Source.allCases, id: \.self) { src in
                    let items = model.models.filter { $0.source == src }
                    if !items.isEmpty {
                        Section {
                            ForEach(items) { m in
                                HStack(spacing: 10) {
                                    Toggle("", isOn: bind(m.id)).toggleStyle(.checkbox).labelsHidden()
                                    Image(systemName: src.symbol).foregroundStyle(.secondary).frame(width: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(m.name).lineLimit(1).truncationMode(.middle)
                                        if let d = m.modified {
                                            Text("Modified \(d.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    SizeText(bytes: m.size)
                                }
                                .contextMenu { RevealMenu(url: m.url) }
                            }
                        } header: {
                            HStack { Text(src.rawValue); Spacer(); Text(Fmt.bytes(items.reduce(0) { $0 + $1.size })).monospacedDigit() }
                        }
                    }
                }
                if !model.caches.isEmpty {
                    Section("Tool caches") {
                        ForEach(model.caches, id: \.url) { c in
                            HStack(spacing: 10) {
                                Toggle("", isOn: bind(c.url.path)).toggleStyle(.checkbox).labelsHidden()
                                Image(systemName: "externaldrive").foregroundStyle(.secondary).frame(width: 20)
                                Text(c.name)
                                Spacer(); SizeText(bytes: c.size)
                            }
                            .contextMenu { RevealMenu(url: c.url) }
                        }
                    }
                }
            }
            .listStyle(.inset)
            ActionBar(selectedCount: model.selectedCount, selectedBytes: model.selectedBytes, actionTitle: "Move to Trash",
                      disabled: model.scanning, action: { confirm = true }) {
                Text("Total models: \(Fmt.bytes(model.totalBytes))").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var mcpList: some View {
        List {
            if model.servers.isEmpty {
                ContentUnavailableView("No MCP servers found", systemImage: "point.3.connected.trianglepath.dotted",
                                       description: Text("Checked Claude Desktop, Claude Code, Cursor, Windsurf, VS Code and Zed."))
            }
            ForEach(model.servers) { s in
                HStack(spacing: 10) {
                    Image(systemName: s.remote ? "network" : "terminal").foregroundStyle(.secondary).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(s.name).font(.body.weight(.medium))
                            Tag(text: s.client, color: .gray)
                            if s.envCount > 0 { Tag(text: "\(s.envCount) env var\(s.envCount == 1 ? "" : "s")", color: .orange) }
                        }
                        Text(s.command).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                    }
                    Spacer()
                    if s.removable {
                        Button("Remove…", role: .destructive) { serverToRemove = s }.buttonStyle(.borderless)
                    } else {
                        Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([s.configURL]) }.buttonStyle(.borderless)
                            .help("Managed by the client; remove it there (e.g. `claude mcp remove \(s.name)`).")
                    }
                }
                .padding(.vertical, 2)
                .contextMenu { RevealMenu(url: s.configURL) }
            }
        }
        .listStyle(.inset)
    }

    private func bind(_ id: String) -> Binding<Bool> {
        Binding(get: { model.checked.contains(id) }, set: { if $0 { model.checked.insert(id) } else { model.checked.remove(id) } })
    }
}
