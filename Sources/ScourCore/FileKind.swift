import Foundation

/// Coarse file categories used by Space Lens filters and colouring.
public enum FileKind: String, CaseIterable, Sendable {
    case image = "Images", video = "Video", audio = "Audio", document = "Documents", archive = "Archives"
    case code = "Code & Dev", app = "Apps & Disk Images", model = "AI Models", other = "Other"

    public var symbol: String {
        switch self {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "music.note"
        case .document: return "doc.text"
        case .archive: return "archivebox"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .app: return "app"
        case .model: return "cpu"
        case .other: return "doc"
        }
    }

    static let map: [String: FileKind] = {
        var m: [String: FileKind] = [:]
        func add(_ k: FileKind, _ exts: String) { for e in exts.split(separator: " ") { m[String(e)] = k } }
        add(.image, "jpg jpeg png gif heic heif tiff tif bmp webp raw cr2 nef arw dng psd ai svg icns")
        add(.video, "mov mp4 m4v avi mkv webm mpg mpeg wmv prores")
        add(.audio, "mp3 m4a aac wav aiff aif flac ogg opus caf")
        add(.document, "pdf doc docx xls xlsx ppt pptx pages numbers key txt rtf md csv epub")
        add(.archive, "zip tar gz tgz bz2 xz 7z rar zst")
        add(.code, "swift m h c cpp rs go py js ts jsx tsx java kt rb php o a dylib so class jar json xml yml yaml log sql db sqlite")
        add(.app, "app dmg pkg iso ipa xip")
        add(.model, "gguf safetensors ckpt pt pth onnx mlmodel mlpackage")
        return m
    }()

    public static func of(name: String) -> FileKind {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return .other }
        return map[name[name.index(after: dot)...].lowercased()] ?? .other
    }
}
