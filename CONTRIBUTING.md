# Contributing

Scour is a small, dependency-free SwiftUI app. Contributions are welcome if they keep it that way.

## Build and test

```bash
swift build && swift run Scour     # debug run
swift test                         # unit tests
./scripts/security_gate.sh         # banned-API gate (also runs in CI)
./build.sh                         # release .app in build/
```

Needs Xcode 16+ (Swift 6 toolchain, language mode 5) on macOS 14+.

## Ground rules

1. **No network code** and no third-party dependencies. The gate enforces both.
2. **File deletion only through `Remover`** (Trash, after `SafePath.check`). Do not call `removeItem` or `unlink` elsewhere.
3. **No shell.** Run tools with `Proc.run` and an argument vector; validate anything you pass.
4. **Logic goes in `ScourCore`** with a unit test; `Scour` holds SwiftUI only.
5. **Follow the HIG:** system controls, semantic colours, text styles, VoiceOver labels on icon-only buttons.
6. Update `KNOWLEDGEBASE.md` when you change the architecture.

## Branches and pull requests

- `main` and `<version>-release` branches are protected: open a pull request, get it approved by the code owner, and let CI pass.
- Branch names: `feature|fix|docs|chore|refactor|test|ci/<kebab-case>`. Release branches are `<major>.<minor>.<patch>-release`
  (see [docs/RELEASING.md](docs/RELEASING.md)); no other branch may contain the word "release".
- Commits must be signed; PRs are squash-merged.

## Layout

See [KNOWLEDGEBASE.md](KNOWLEDGEBASE.md) for the directory map and design decisions.

By contributing you agree your work is released under the MIT License.
