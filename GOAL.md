# GOAL: Scour 1.2.0 public release prep

**One sentence:** a clean, documented repo with no personal data that can be made public, plus a verified DMG, and an Uninstaller that looks right.

## Stop rule
When every box is checked, reply **"STOP PROJECT WORK"** and stop. Making the repo public, force-pushing, tagging and publishing releases are
the owner's decisions: they are prepared, never done by the assistant.

## P0
- [x] Sensitive-data audit of tree, history and release binary; findings reported to the owner (history: author email in every commit)
- [x] Uninstaller UI redone and checked against a real screenshot
- [x] Code cleanup: dead code, naming, no warnings (`-warnings-as-errors` as in CI)
- [x] Docs: README (install, features, security model, build), LICENSE, SECURITY.md, CONTRIBUTING.md, KNOWLEDGEBASE trimmed of personal narrative
- [x] Repo hygiene: .gitignore, CI/release workflows reviewed for public repo, issue/PR templates, CLAUDE.md self-contained
- [x] Version 1.2.0; DMG + SHA256SUMS built locally and verified (mounts, signature, no personal paths inside)
- [x] Tests + security gate green

## Non-goals
New features, new panes, history rewrite or repo visibility changes without the owner's say-so.
