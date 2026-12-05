# CLAUDE.md

Native macOS app (SwiftUI, Swift 6 toolchain in language mode 5, macOS 14+, SwiftPM, zero dependencies).
Read `KNOWLEDGEBASE.md` first for the architecture and `CONTRIBUTING.md` for the rules.

- Never add network code. Never delete files outside `Remover` (everything goes to the Trash after `SafePath.check`).
- No shell: use `Proc.run` with argument vectors. Keep `scripts/security_gate.sh` and `swift test` green.
- Logic in `ScourCore` (tested), UI in `Scour`. Update `KNOWLEDGEBASE.md` after significant changes.
- Release builds must not contain personal paths: do not hard-code home directories or machine names.
