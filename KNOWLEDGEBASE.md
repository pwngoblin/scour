# KNOWLEDGEBASE: Scour architecture

## Stack
Swift 6 toolchain (language mode 5), SwiftUI, macOS 14+, SwiftPM only, **zero dependencies**.
Targets: `ScourCore` (pure logic, tested) · `Scour` (SwiftUI app) · `ScourTests`.
Not sandboxed (a cleaner cannot be); Hardened Runtime + ad-hoc signature; one entitlement: Apple Events (Finder).

## Directory map
| Path | Role |
|---|---|
| `Sources/ScourCore/Remover.swift` | The only file-removal path: `SafePath` check → Trash; admin items via a Finder Apple Event; `emptyTrash()` |
| `SafePath.swift` | Deny-by-default guard (protected roots/prefixes, allowed roots, symlink-safe canonicalisation) |
| `Proc.swift` | Subprocesses with an argument vector, fixed environment, timeout and output cap |
| `SpaceScanner.swift`, `Treemap.swift`, `FileKind.swift` | Parallel `getattrlistbulk` walker (skips other mount points, dedupes hard links, folds small files); squarified layout; type categories |
| `DuplicateFinder.swift`, `ScanHistory.swift` | Size → head hash → SHA-256 duplicates; folder sizes of the last scan per root |
| `UsageStore.swift`, `SecureJSON.swift` | Totals file and the shared private-JSON reader/writer (0600/0700, atomic, symlink/owner/size checks) |
| `AppCatalog`, `Footprint`, `Leftovers`, `Matcher`, `LibraryLocations` | Uninstaller and leftover detection |
| `MalwareScanner`, `Signatures`, `BuiltinSignatures`, `CodeSign` | IOC database, heuristics, code-signature classification |
| `LaunchItems.swift` | launchd plists, loaded state, bootout |
| `AIModels.swift`, `MCPScanner.swift`, `DevJunk.swift`, `Docker.swift` | Models (Ollama blobs refcounted), MCP configs, developer caches/build folders, Docker via the CLI |
| `Purgeable.swift` | Volume capacity, local snapshots, thinning, pressure-fill balloon |
| `Sources/Scour/` | `ScourApp`, `AppState`, `Pane`, `UsageModel`; `Views/` one view (+ model) per tool, `Components`, `Theme` |
| `scripts/security_gate.sh`, `build.sh`, `Packaging/` | Static gate, bundle/DMG build, Info.plist and entitlements |

## Security boundaries
- Removals: `Remover.trash` → `SafePath.check` → Trash. Exceptions (each confirmed): Docker items (`docker … rm`, never `-f`, IDs validated), Empty Trash (Finder), MCP entries (JSON edit + 0600 backup).
- Subprocesses: `launchctl`, `tmutil`, `docker`. No shell anywhere; no sockets or `URLSession` (enforced by the gate).
- Local state: `usage.json` (totals, no paths) and `history.json` (relative folder sizes) in Application Support, mode 0600.

## Behaviour worth knowing
- Pre-selected by default: high-confidence items that are not Application Support / Containers / Group Containers; Docker items and project build folders are never pre-selected.
- Space Lens groups items smaller than a setting (default 2 MB). Whole-disk scans skip every other mount point (this also prevents double counting).
- Full Disk Access is tied to the code signature: replacing the app with a differently signed build drops the grant.
- Purge floor (default 5 GB) is enforced by the balloon fill; it stops when purgeable space is nearly gone or the system stops releasing.
- Known limits: no Login Items (BTM) enumeration, no browser-extension scan, receipts are not used for leftover detection.

## Testing
`swift test` (unit tests with temporary directories only). `SCOUR_SMOKE=1 swift test --filter SmokeTests` runs every scanner read-only against the real machine.

## Releases and repo rules
Release branches `<x.y.z>-release`; tag `vX.Y.Z` on its tip → `release.yml` builds the universal ad-hoc-signed DMG and `SHA256SUMS.txt`. Release builds must not contain personal paths (checked with `strings`).
Branch/tag protection lives in `.github/rulesets/*.json`, applied with `scripts/apply_repo_rules.sh` (needs a public repo); branch naming in `scripts/check_branch_name.sh`. Details: `docs/RELEASING.md`.
