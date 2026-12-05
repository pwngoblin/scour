import SwiftUI
import ScourCore

enum Pane: String, CaseIterable, Identifiable, Hashable {
    case overview, uninstaller, leftovers, malware, launchItems, spaceLens, aiModels, developer, purgeable
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .uninstaller: return "Uninstaller"
        case .leftovers: return "Leftovers"
        case .malware: return "Malware Scan"
        case .launchItems: return "Launch Agents"
        case .spaceLens: return "Space Lens"
        case .aiModels: return "AI & MCP"
        case .developer: return "Developer Junk"
        case .purgeable: return "Purgeable Space"
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .uninstaller: return "trash.square"
        case .leftovers: return "archivebox"
        case .malware: return "checkmark.shield"
        case .launchItems: return "bolt.horizontal.circle"
        case .spaceLens: return "circle.hexagongrid"
        case .aiModels: return "cpu"
        case .developer: return "hammer"
        case .purgeable: return "externaldrive.badge.timemachine"
        }
    }
    var tint: Color {
        switch self {
        case .overview: return .blue
        case .uninstaller: return .pink
        case .leftovers: return .orange
        case .malware: return .green
        case .launchItems: return .yellow
        case .spaceLens: return .indigo
        case .aiModels: return .purple
        case .developer: return .brown
        case .purgeable: return .teal
        }
    }
    var group: String {
        switch self {
        case .overview: return ""
        case .uninstaller, .leftovers: return "Applications"
        case .malware, .launchItems: return "Protection"
        case .spaceLens, .aiModels, .developer, .purgeable: return "Storage"
        }
    }
}

extension Pane {
    var blurb: String {
        switch self {
        case .overview: return ""
        case .uninstaller: return "Remove apps completely, with their support files."
        case .leftovers: return "Files left behind by apps you already deleted."
        case .malware: return "Known adware, malware and suspicious persistence."
        case .launchItems: return "Everything that starts automatically."
        case .spaceLens: return "Map what takes up space, anywhere on disk."
        case .aiModels: return "Local LLMs, model caches and MCP servers."
        case .developer: return "Xcode, package caches and old build folders."
        case .purgeable: return "Space macOS holds as purgeable."
        }
    }
}

extension Pane {
    init(tool: UsageTool) {
        switch tool {
        case .uninstaller: self = .uninstaller
        case .leftovers: self = .leftovers
        case .malware: self = .malware
        case .launchItems: self = .launchItems
        case .spaceLens: self = .spaceLens
        case .aiModels: self = .aiModels
        case .developer: self = .developer
        case .purgeable: self = .purgeable
        }
    }
}
