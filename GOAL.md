# GOAL: Scour 1.1

**One sentence:** a fast, trustworthy, HIG-native Mac cleaner that shows exactly what it will remove,
and covers what a developer's Mac actually fills up with (apps, caches, build folders, Docker, AI models).

## Stop rule
When every **P0** box below is checked, the assistant replies **"STOP PROJECT WORK"** and does nothing further
until the user writes a new goal. No new features, no polishing passes, no "while I'm here" refactors.

## P0 — must ship for 1.1
- [x] Scanner: whole-disk scan < 30 s on a 500 GB SSD, sizes match System Settings within the unreadable gap (15 s, 2026-12-05)
- [x] HIG shell: title-bar subtitle + toolbar actions, grouped forms, tabbed Settings
- [x] Overview dashboard + tiny private stats file (space cleaned, items, per-tool chart)
- [x] Space Lens: treemap, files, duplicates, filters, growth vs last scan, Quick Look, drag out
- [x] AI & MCP pane (Ollama, LM Studio, HF… + MCP servers)
- [x] Developer Junk (Xcode, package caches, project build folders)
- [x] Empty Trash with confirmation
- [x] Security audit pass; findings fixed (2026-12-05: MCP backup permissions)
- [x] Docker: images, containers, volumes, build cache listed with sizes; removal via Docker itself, volumes never pre-selected
- [x] Purge preview: user sees exactly what each purge action will do/delete before confirming; snapshots individually selectable
- [x] Uninstaller redesign (clear list → detail → grouped files, obvious primary action)
- [x] Tests green, `scripts/security_gate.sh` green, KNOWLEDGEBASE.md + README updated, app built and installed to /Applications

## P1 — only if the user asks
- Per-project Claude Code MCP servers · second pass on Leftovers/Malware/Launch Agents rows · Docker live-daemon verification

## Non-goals (explicitly out)
Scheduled scans, menu-bar gauge, live scan results, incremental scan cache, auto-update, any network code, accounts/telemetry.
