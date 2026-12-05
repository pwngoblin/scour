import Foundation

/// A locally stored AI model (or model cache) that can be removed to reclaim disk space.
public struct AIModel: Identifiable, Sendable, Hashable {
    public enum Source: String, CaseIterable, Sendable {
        case ollama = "Ollama", lmStudio = "LM Studio", huggingFace = "Hugging Face", gpt4all = "GPT4All"
        case jan = "Jan", whisper = "Whisper", torch = "PyTorch Hub", comfy = "ComfyUI / Stable Diffusion"
        public var symbol: String {
            switch self {
            case .ollama: return "shippingbox"
            case .lmStudio: return "macwindow"
            case .huggingFace: return "face.smiling"
            case .gpt4all, .jan: return "bubble.left.and.text.bubble.right"
            case .whisper: return "waveform"
            case .torch: return "flame"
            case .comfy: return "photo.artframe"
            }
        }
    }
    public let id: String
    public let name: String
    public let source: Source
    public let url: URL            // folder or file that represents the model
    public let size: Int64
    public let modified: Date?
    /// Ollama only: manifest file and the blob digests it references.
    public let ollamaManifest: URL?
    public let ollamaDigests: [String]
    public let ollamaRoot: URL?
}

public enum AIModelScanner {
    public static func scan(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> [AIModel] {
        var out = ollama(home: home)
        out += folders(source: .lmStudio, roots: [".lmstudio/models", ".cache/lm-studio/models"], depth: 2, home: home)
        out += folders(source: .huggingFace, roots: [".cache/huggingface/hub"], depth: 1, home: home,
                       prefix: "models--", rename: { $0.replacingOccurrences(of: "models--", with: "").replacingOccurrences(of: "--", with: "/") })
        out += folders(source: .gpt4all, roots: ["Library/Application Support/nomic.ai/GPT4All"], depth: 1, home: home, files: ["gguf", "bin"])
        out += folders(source: .jan, roots: ["jan/models", "Library/Application Support/Jan/data/models"], depth: 1, home: home)
        out += folders(source: .whisper, roots: [".cache/whisper"], depth: 1, home: home, files: ["pt", "bin", "gguf"])
        out += folders(source: .torch, roots: [".cache/torch/hub/checkpoints"], depth: 1, home: home, files: ["pth", "pt", "bin", "safetensors"])
        out += folders(source: .comfy, roots: ["ComfyUI/models/checkpoints", "stable-diffusion-webui/models/Stable-diffusion"], depth: 1, home: home,
                       files: ["safetensors", "ckpt", "pt"])
        return out.sorted { $0.size > $1.size }
    }

    // MARK: Ollama

    struct Manifest: Decodable {
        struct Layer: Decodable { let digest: String; let size: Int64? }
        let config: Layer?
        let layers: [Layer]?
    }

    static func ollama(home: URL) -> [AIModel] {
        let root = ProcessInfoEnv.ollamaModels(home: home)
        let manifests = root.appendingPathComponent("manifests")
        let blobs = root.appendingPathComponent("blobs")
        let fm = FileManager.default
        guard let en = fm.enumerator(at: manifests, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]) else { return [] }
        var items: [(URL, [String], Date?)] = []
        for case let u as URL in en {
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let data = try? Data(contentsOf: u), data.count < 1 << 20,
                  let m = try? JSONDecoder().decode(Manifest.self, from: data) else { continue }
            let digests = ([m.config?.digest].compactMap { $0 } + (m.layers ?? []).map(\.digest))
                .filter { $0.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil }
            items.append((u, Array(Set(digests)), (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate))
        }
        var refs: [String: Int] = [:]
        for (_, d, _) in items { for x in d { refs[x, default: 0] += 1 } }
        return items.map { (u, digests, date) in
            let rel = u.path.replacingOccurrences(of: manifests.path + "/", with: "").split(separator: "/").map(String.init)
            // registry.ollama.ai / library / llama3 / latest
            var parts = Array(rel.dropFirst())
            if parts.first == "library" { parts.removeFirst() }
            let tag = parts.popLast() ?? "latest"
            let name = parts.joined(separator: "/") + ":" + tag
            let exclusive = digests.filter { refs[$0] == 1 }
            let size = exclusive.reduce(Int64(0)) { $0 + DiskSize.allocated(blobs.appendingPathComponent($1.replacingOccurrences(of: ":", with: "-"))) }
            return AIModel(id: "ollama:" + u.path, name: name, source: .ollama, url: u, size: size, modified: date,
                           ollamaManifest: u, ollamaDigests: digests, ollamaRoot: root)
        }
    }

    /// Files to trash for removing `selected`: each manifest plus blobs no remaining model still needs.
    public static func removalPlan(selected: [AIModel], all: [AIModel]) -> [URL] {
        var urls: [URL] = []
        let selIDs = Set(selected.map(\.id))
        let keep = all.filter { $0.source == .ollama && !selIDs.contains($0.id) }
        let keptDigests = Set(keep.flatMap(\.ollamaDigests))
        for m in selected {
            guard m.source == .ollama, let root = m.ollamaRoot, let man = m.ollamaManifest else { urls.append(m.url); continue }
            urls.append(man)
            for d in m.ollamaDigests where !keptDigests.contains(d) {
                let f = root.appendingPathComponent("blobs").appendingPathComponent(d.replacingOccurrences(of: ":", with: "-"))
                if FileManager.default.fileExists(atPath: f.path) { urls.append(f) }
            }
        }
        return Array(Set(urls))
    }

    // MARK: Folder-based stores

    static func folders(source: AIModel.Source, roots: [String], depth: Int, home: URL,
                        prefix: String? = nil, files: [String]? = nil,
                        rename: ((String) -> String)? = nil) -> [AIModel] {
        let fm = FileManager.default
        var out: [AIModel] = []
        for r in roots {
            let base = home.appendingPathComponent(r)
            func visit(_ dir: URL, level: Int) {
                guard let kids = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                                                             options: [.skipsHiddenFiles]) else { return }
                for k in kids {
                    let isDir = (try? k.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                    let name = k.lastPathComponent
                    if isDir && level < depth { visit(k, level: level + 1); continue }
                    if let prefix, !name.hasPrefix(prefix) { continue }
                    if let files, !isDir, !files.contains(k.pathExtension.lowercased()) { continue }
                    if files != nil && isDir { continue }
                    let size = DiskSize.allocated(k)
                    guard size >= 1 << 20 else { continue }
                    var title = rename?(name) ?? name
                    if level > 0 && rename == nil, depth > 1 { title = dir.lastPathComponent + "/" + name }
                    let date = (try? k.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                    out.append(AIModel(id: "\(source.rawValue):" + k.path, name: title, source: source, url: k, size: size, modified: date,
                                       ollamaManifest: nil, ollamaDigests: [], ollamaRoot: nil))
                }
            }
            visit(base, level: 0)
        }
        return out
    }
}

enum ProcessInfoEnv {
    /// Honours the standard OLLAMA_MODELS override.
    static func ollamaModels(home: URL) -> URL {
        if let p = ProcessInfo.processInfo.environment["OLLAMA_MODELS"], p.hasPrefix("/") { return URL(fileURLWithPath: p) }
        return home.appendingPathComponent(".ollama/models")
    }
}
