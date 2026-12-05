# Security policy

Scour deletes files, so its safety model matters. Please report problems privately.

## Reporting a vulnerability

Use GitHub's **private vulnerability reporting**: the repository's *Security* tab › *Report a vulnerability*.
Please do not open a public issue for something exploitable. You will get a first answer within a week.

Useful reports include: a path that gets past `SafePath` and removes something it should not, a way to make Scour
run a command or load code from untrusted input, or a way to make it read or write outside its private files.

## Security model

- **Offline.** No network code of any kind. `scripts/security_gate.sh` fails the build if `URLSession`, `NWConnection`
  and similar APIs appear.
- **One delete path.** Every file removal goes through `Remover`, which checks `SafePath` (deny-by-default for system
  locations) and then moves the item to the Trash. Exceptions, each behind a confirmation: Docker items (removed by Docker),
  *Empty Trash* (through Finder), and MCP server entries (a config edit that saves a private `.scour-backup` first).
- **No shell, no root.** Subprocesses (`launchctl`, `tmutil`, `docker`) run with an explicit argument vector and a fixed
  environment; identifiers are validated first. Scour never runs as root; administrator-owned items are handed to Finder,
  which shows the standard macOS prompt.
- **Private local files.** `usage.json` (totals only, no paths) and `history.json` (relative folder sizes) live in
  `~/Library/Application Support/Scour/`, mode 0600 in a 0700 folder, written atomically; reads refuse symlinks, other owners and oversize files.
- **Hardened Runtime**, ad-hoc signed. Releases are not notarized: verify the DMG with the published SHA-256.
