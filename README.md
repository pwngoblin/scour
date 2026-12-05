# Scour

A lean, native, offline Mac cleaner. Pure Swift + SwiftUI, zero dependencies, a fast parallel disk scanner.

| Feature | What it does |
|---|---|
| **Uninstaller** | Removes an app with its preferences, caches, containers, saved state, logs, crash reports, launch agents/daemons, privileged helpers and install receipts. You can also reset an app (remove its data, keep the app). Drag and drop is supported. |
| **Leftovers** | Finds support files from apps that are no longer installed. It checks against the apps on disk and against LaunchServices. |
| **Malware Scan** | Offline scan for known indicators (paths, launchd labels, bundle IDs, SHA-256) plus persistence heuristics: temp-folder or hidden programs, fake `com.apple.*` jobs, `curl \| sh` loaders, hidden unsigned binaries and broken signatures. Has a quick mode and a deep mode. |
| **Launch Agents** | Shows every user agent, global agent and daemon: running state, code signature and missing programs. You can stop a job for this session or remove it. |
| **Space Lens** | Scans the home folder, the whole disk (about 15 s on an SSD) or any folder into a treemap you can drill into. Also a file list with type and age filters, duplicate finder (SHA-256), growth since your last scan, Quick Look and drag out to Finder. |
| **AI & MCP** | Finds local models (Ollama, LM Studio, Hugging Face, GPT4All, Jan, Whisper…) and MCP servers configured in Claude Desktop, Cursor, Windsurf and VS Code. Removes models via the Trash and MCP entries with a private backup. |
| **Developer Junk** | Xcode data, package-manager caches, project build folders (`node_modules`, `target`, `.build`…) and Docker images, stopped containers, volumes and build cache. Docker items are removed by Docker itself. |
| **Purgeable Space** | Shows purgeable space. Can delete chosen local Time Machine snapshots, ask macOS to purge, or force a release by filling the disk with a temporary file, with a safety floor. Every action shows what it will do before it runs. |
| **Overview** | A dashboard: storage, space cleaned so far (a tiny private stats file, no paths), Trash size with Empty Trash, and suggestions. |

Every file removal goes to the **Trash**, so it can be undone. The exceptions are Docker items (removed by Docker) and Empty Trash, and both ask first. Root-owned items are passed to Finder, which shows the standard macOS administrator prompt. Scour itself never runs as root.

## Build & run

Requires Xcode 16+ (or matching Command Line Tools) on macOS 14+.

```bash
git clone <your-repo-url> Scour && cd Scour
./build.sh                 # → build/Scour.app
./build.sh --install       # also copies to /Applications
./build.sh --dmg           # also build/Scour-<ver>.dmg + SHA256SUMS.txt
open build/Scour.app
```

Development loop:

```bash
swift build && swift run Scour
swift test
./scripts/security_gate.sh
```

### First launch (unsigned build)

```bash
xattr -cr /Applications/Scour.app
```

### Permissions

1. **Full Disk Access** (needed for complete results): System Settings › Privacy & Security › Full Disk Access › add Scour. The in-app banner links straight to it.
2. **Automation › Finder**: macOS asks the first time you remove an administrator-owned item, such as a file in `/Library/LaunchDaemons`.

## Custom malware signatures

Put a `signatures.json` in `~/Library/Application Support/Scour/`. Settings › Reveal Folder opens that folder. The schema is the same as `Sources/ScourCore/BuiltinSignatures.swift`:

```json
{ "version": "local-1",
  "families": [ { "name": "Example", "severity": "high",
                  "paths": ["~/Library/LaunchAgents/com.bad.agent.plist"],
                  "labels": ["com.bad.*"], "bundleIDs": ["com.bad.app"],
                  "sha256": ["<64 hex chars>"] } ] }
```

Invalid files are rejected as a whole and reported in the app. Overly broad patterns such as `~/*` are refused.

## CI/CD

- `.github/workflows/ci.yml` runs on every push and PR: security gate, warnings-as-errors build, unit tests, bundle and signature verification, and CodeQL (`security-extended`).
- `.github/workflows/release.yml` runs on a `v*.*.*` tag or manually. It builds the ad-hoc signed `.app`, `.dmg` and `SHA256SUMS.txt` and publishes a GitHub Release.
- All actions are pinned to commit SHAs. The top-level `permissions: {}` and write access are granted only to the release job.

**GitHub setup (done):** the repo is private. The `production` environment exists and only deploys
from `v*.*.*` tags. GitHub Free doesn't allow *Required reviewers* on private repos. Releases are still
manual, because only the owner can push a version tag or run the workflow. If the account moves to Pro,
add the rule: Settings › Environments › `production` › **Required reviewers** › add yourself.

CodeQL results aren't uploaded, because code scanning on private repos needs Advanced Security. The CI
job reads the results itself and fails on any finding with security-severity ≥ 7.0 (high/critical).

Then release:

```bash
git tag v1.0.0 && git push origin v1.0.0   # builds the .dmg + SHA256SUMS and publishes a Release
```

## Why native and not a Mac-hosted PWA?

The global rules (§4B) classify file cleaners as native macOS apps. Scour needs direct file-system, launchd, LaunchServices and code-signing access, and it has **no reason to be reachable over the network**. Running it as a LAN or Teleport web service would expose file deletion over the network. So the app opens no sockets, and the LAN, Teleport, mTLS and passkey requirements don't apply.
