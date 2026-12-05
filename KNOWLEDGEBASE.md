# KNOWLEDGEBASE — Scour (com.local.scour)

## Stack
- Swift 6 toolchain, language mode 5, SwiftUI, macOS 14+. SwiftPM only, **zero deps**.
- Targets: `ScourCore` (pure logic, tested) · `Scour` (SwiftUI app) · `ScourTests` (XCTest).
- No network, no DB, no persistence except `@AppStorage` prefs + optional user `signatures.json`.
- Not sandboxed (incompatible with a cleaner); Hardened Runtime + ad-hoc sign; entitlement: apple-events only.

## Directory map
| Path | Role |
|---|---|
| `Sources/ScourCore/Proc.swift` | Run binaries via argv only (no shell), fixed PATH, timeout, output cap |
| `SafePath.swift` | Deny-by-default guard for every removal (protected roots/prefixes, allowed roots) |
| `Remover.swift` | **Only** delete path: `trashItem` → fallback raw Finder `core/delo` Apple Event (admin prompt) |
| `LibraryLocations.swift` | All ~/Library + /Library locations, `Entry` listing, key/suffix normalization |
| `Matcher.swift` | Bundle-ID shape, normalization (team/group/ByHost), longest-owner attribution, Apple namespace |
| `AppCatalog.swift` | Enumerate .app in /Applications, ~/Applications, /System/Applications (depth 2); LS lookup |
| `Footprint.swift` | Files related to one app (uninstaller) |
| `Leftovers.swift` | Orphans: reverse-DNS entries w/o installed or LS-known owner; vendor-installed → low confidence; receipts excluded |
| `LaunchItems.swift` | Parse launchd plists, `launchctl print` loaded state, bootout, remove |
| `CodeSign.swift` | SecStaticCode: Apple/AppStore/DevID/notarized/adhoc/unsigned/invalid |
| `Signatures.swift`, `BuiltinSignatures.swift` | IOC DB (Codable, validated, ≤2 MB), fnmatch globs, user overlay file |
| `MalwareScanner.swift` | IOC + heuristics; quick (targeted dirs) / deep (home, /Applications, /Library…) |
| `SpaceScanner.swift`, `Treemap.swift` | fts walk, post-order pruning (< minItemSize folded into "other"), squarified layout |
| `Purgeable.swift` | Volume capacities, tmutil snapshots/thin, balloon fill with free-space floor |
| `Permissions.swift` | Full Disk Access probe |
| `Sources/Scour/ScourApp.swift` | App, `Pane` enum, `AppState`, NavigationSplitView, Go menu (⌘1–7) |
| `Sources/Scour/Views/*` | One view + `@Observable` model per feature; `Components.swift` shared UI |
| `Packaging/` | Info.plist template, entitlements |
| `scripts/make_icon.swift` | Renders icns; `scripts/security_gate.sh` static gate |
| `build.sh` | universal build → bundle → icon → codesign runtime → optional dmg/SHA256SUMS |

## Security boundaries
- All deletes: `Remover.trash` → `SafePath.check` (canonical parent, symlink itself never followed) → Trash.
- Root-owned: Finder Apple Event with typed `fileURL` descriptors (no script source ⇒ no injection).
- Subprocesses: `/bin/launchctl` (print, bootout), `/usr/bin/tmutil` (list/delete/thin). Snapshot IDs regex-validated.
- Balloon file: `O_CREAT|O_EXCL|O_NOFOLLOW`, 0600, dir 0700, always unlinked; stale cleanup at launch.
- Signature overlay: strict Codable, size/len limits, hash format, broad globs rejected.
- No sockets/URLSession (enforced by security_gate.sh).

## Defaults / heuristics
- Pre-selected only: confidence high AND kind not in {Application Support, Containers, Group Containers}.
- Malware pre-selects severity ≥ medium. Unsigned launch items / invalid app signatures = low.
- Space Lens min item 2 MB (setting). "/" scan skips /System/Volumes, /Volumes, /dev, /net, /home.
- Purge floor 5 GB (setting), 15 min limit, stops when purgeable < 256 MB or system stops releasing for 20 s.

## Repo / CI
- GitHub: `pwngoblin/scour` (private, branch `main`). Env `production`: tag policy `v*.*.*`; no required
  reviewers (GitHub Free blocks them on private repos; user chose to stay private 2026-11-14).
- CI CodeQL: `upload: never` (no Advanced Security on Free private repos), so the job fails on its own when security-severity is ≥ 7.0.

- Released: **v1.0.0** (2026-11-14) — universal DMG + SHA256SUMS on GitHub Releases, built by release.yml.

## Status
- Built & verified: all 6 features, 24 unit tests + 1 opt-in smoke test, release build clean, gate passing.
- 2026-11-14 UI pass (driven via screencapture + synthetic clicks): all 7 panes exercised read-only.
  Fixed: Space Lens FTS_DNR stack bug (unreadable dir swallowed later siblings), vendor-nested
  support folders (`Application Support/Google/Chrome`), rotated logs (`warp.log.old.N`) flagged as
  leftovers, "Zero KB" → "No access" for TCC-blocked folders, ActionBar truncation (collapses to menu),
  empty-state header centering, Overview card heights, Launch Agents table width at min window size.
- Smoke test: `SCOUR_SMOKE=1 swift test --filter SmokeTests` — runs every scanner read-only on this Mac.
- Memory: ~110–120 MB idle after launch, ~200 MB after a home Space Lens scan (earlier 41 MB figure was wrong).
- **FDA + ad-hoc signing:** every rebuild changes the cdhash, so macOS drops the Full Disk Access grant.
  Install once to /Applications and grant there; a stable self-signed identity would fix it permanently.
- Known limits: no BTM (Login Items) enumeration (needs root `sfltool`); no browser-extension scan;
  receipts are not used for leftovers; deleting snapshots may need admin (tmutil error surfaced);
  group rows in Leftovers still show "Zero KB" for TCC-blocked group containers.

## 2026-12-05 redesign
- UI: plain large-title headers (no icon tiles), shadow cards (`.card()`), material action bar.
- Space Lens: nested treemap (1 level peek), click=select / double-click=open, % per row, "Largest Files" mode,
  `CoverageStrip` reconciles Mapped vs Disk used (gap = no FDA / snapshots / purgeable). Overview legend relabelled.
- HIG pass: `FeatureHeader` now puts actions in the window toolbar (`.primaryAction`) + one-line subtitle; title is the nav title.
- New pane **AI & MCP** (`AIModels.swift`, `MCPScanner.swift`, `AIModelsView.swift`): Ollama (manifests+blobs, refcounted, honours OLLAMA_MODELS),
  LM Studio, HF hub, GPT4All, Jan, Whisper, Torch, ComfyUI → all removal via `Remover` (Trash). MCP servers from Claude Desktop/Cursor/Windsurf/VS Code
  can be removed (JSON edit + `.scour-backup`); Claude Code (`~/.claude.json`) and Zed are read-only. Env values are never displayed. 2 new tests.
- **Scanner rewrite (2026-12-05):** `SpaceScanner` now uses `getattrlistbulk` + parallel per-directory tasks (OperationQueue),
  folds small files while reading (no node per file), hard links deduped by fileID. Sizes identical to the old fts walker;
  ~Library 14.0s→5.0s, ~/ 24.8s→7.1s in a debug build. Tests: `ScannerTests`.
- **UI rebuild (HIG):** `Theme.swift` (Metrics, `.pane(subtitle:)`): subtitle in title bar (`navigationSubtitle`), actions in window toolbar,
  no in-content headers. Overview/Purgeable use grouped `Form` (System Settings style); Settings is a tabbed window; flat banners/badges,
  `.bar` action bar. Min text size 10 pt.
- **Dashboard + stats:** `UsageStore` (core) writes ~/Library/Application Support/Scour/usage.json (0600, dir 0700, atomic, symlink/owner/size checked, no paths). `Usage.shared` records after every Trash op; Overview is a dashboard (tiles, Swift Charts per tool, suggestions).
- **Space Lens v2:** modes Folders/Files/Duplicates; search + type + age filters; ▲▼ growth vs last scan (`ScanHistory`, history.json 0600); Quick Look (space); drag rows to Finder; duplicates via SHA-256 (`DuplicateFinder`), one copy always kept; `SecureJSON` shared by UsageStore/ScanHistory; `FileKind`.
- **Scanner fix (2026-12-05):** skip every other mount point (`getmntinfo`) — previously /System/Volumes/* firmlink target, cryptex/simulator images were walked
  again: "/" took 126 s and mapped 630 GB on a 500 GB disk. Now 15.2 s (release), 222 GB mapped, 2.1M items.
- **Developer Junk pane** (`DevJunk.swift`): tool caches + project build folders (node_modules/target/.build/Pods/venv… only with a sibling marker file, never descends into build dirs). Build folders are opt-in (not pre-selected).
- **Empty Trash**: `Remover.emptyTrash()` (Finder `fndr/empt` Apple Event) from the Overview Trash tile, with confirmation.
- Uninstaller uses `HSplitView` (resizable list/detail).
- **Docker** (`Docker.swift`): `docker system df -v --format json` via `Proc` (argv only, HOME passed explicitly), tolerant parser, IDs/volume names regex-validated, removal via `docker image|container|volume rm` / `builder prune` (never `-f`). Volumes never pre-selected. Parser not yet verified against a live daemon (Docker was stopped when built).
- **Purge preview:** `PurgePlanSheet` lists what each action does; snapshots individually selectable.
- **Uninstaller:** HSplitView, sidebar-style app list, header with total size, per-kind tri-state sections, Select menu.
- **Security audit (2026-12-05):** one finding fixed: MCP config backup was default-mode (0644) → now 0600, original mode preserved. See `GOAL.md` for scope; version 1.1.0.
