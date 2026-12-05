# Scour

A native, offline Mac cleaner for people who want to see exactly what it will remove.
Pure Swift and SwiftUI, no dependencies, no network code, no telemetry.

- **Fast.** A whole-disk scan of a 500 GB SSD takes about 15 seconds (parallel `getattrlistbulk` walker).
- **Safe by construction.** Every file removal is checked against a deny-list and goes to the **Trash**, so it can be undone.
- **Built for developer Macs:** apps, leftovers, caches, build folders, Docker, local AI models and MCP servers.

## Features

| Tool | What it does |
|---|---|
| **Overview** | Dashboard: storage, space cleaned so far (a tiny private file, no paths), Trash size with *Empty Trash*, suggestions. |
| **Uninstaller** | Removes an app with its preferences, caches, containers, saved state, logs, launch agents, helpers and receipts. Or reset it: remove the data, keep the app. Drag an app onto the window to select it. |
| **Leftovers** | Support files from apps that are no longer installed, checked against the apps on disk and LaunchServices. |
| **Malware Scan** | Offline check for known indicators (paths, launchd labels, bundle IDs, SHA-256) plus persistence heuristics. Quick and deep modes. Complements Apple's XProtect. |
| **Launch Agents** | Every user agent, global agent and daemon with running state, code signature and missing programs. Stop for this session or remove. |
| **Space Lens** | Treemap of any folder or the whole disk. Also a file list with type and age filters, a duplicate finder (SHA-256), growth since the last scan, Quick Look, and drag out to Finder. |
| **AI & MCP** | Local models (Ollama, LM Studio, Hugging Face, GPT4All, Jan, Whisper…) and MCP servers from Claude Desktop, Claude Code, Cursor, Windsurf, VS Code and Zed. |
| **Developer Junk** | Xcode data, package-manager caches, project build folders (`node_modules`, `target`, `.build`…) and Docker images, stopped containers, volumes and build cache. |
| **Purgeable Space** | Delete chosen local Time Machine snapshots, ask macOS to purge, or force a release. Each action shows what it will do first. |

## Install

1. Download `Scour-<version>.dmg` and `SHA256SUMS.txt` from [Releases](../../releases).
2. Verify: `shasum -a 256 -c SHA256SUMS.txt`
3. Drag Scour to **Applications**. The build is ad-hoc signed and not notarized, so on first launch run
   `xattr -cr /Applications/Scour.app` or right-click › Open.

Requires macOS 14 or later (Apple silicon and Intel).

### Permissions

- **Full Disk Access** (recommended): System Settings › Privacy & Security › Full Disk Access › add Scour.
  Without it some folders cannot be read. The app tells you when it is missing. macOS drops the grant when the app is replaced by a differently signed build.
- **Automation › Finder:** asked the first time you remove an administrator-owned item or empty the Trash.

## Safety model

See [SECURITY.md](SECURITY.md). In short: offline; one delete path (`Remover`, Trash only); no shell and no root;
private 0600 files for the two small bits of local state; Hardened Runtime. The exceptions (Docker removal, Empty Trash,
MCP config edits) each ask first.

## Build

```bash
swift build && swift run Scour        # debug
swift test                            # unit tests
./scripts/security_gate.sh            # banned-API gate
./build.sh                            # → build/Scour.app
./build.sh --install                  # also copies to /Applications
./build.sh --dmg                      # also build/Scour-<ver>.dmg + SHA256SUMS.txt
```

Xcode 16 or newer is required. `SCOUR_VERSION=x.y.z ./build.sh` overrides the version.

## Custom malware signatures

Put a `signatures.json` in `~/Library/Application Support/Scour/` (Settings › Scanning › Reveal Folder). Same schema as the built-in set:

```json
{ "version": "local-1",
  "families": [ { "name": "Example", "severity": "high",
                  "paths": ["~/Library/LaunchAgents/com.bad.agent.plist"],
                  "labels": ["com.bad.*"], "bundleIDs": ["com.bad.app"],
                  "sha256": ["<64 hex chars>"] } ] }
```

Invalid files are rejected as a whole and reported in the app. Overly broad patterns such as `~/*` are refused.

## Project

- [KNOWLEDGEBASE.md](KNOWLEDGEBASE.md): architecture and design decisions
- [CONTRIBUTING.md](CONTRIBUTING.md): rules and workflow
- CI (`.github/workflows`): security gate, warnings-as-errors build, tests, CodeQL on every push; tagging `vX.Y.Z` builds and publishes the DMG.

Licensed under the [MIT License](LICENSE).
