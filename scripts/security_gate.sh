#!/bin/bash
# Static security gate for Scour (run locally and in CI). Fails on banned patterns.
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="Sources"
fail=0
check() { # <description> <extended-regex>
  if grep -RInE --include='*.swift' "$2" "$SRC" >/tmp/scour_gate.$$ 2>/dev/null; then
    echo "✗ $1"; cat /tmp/scour_gate.$$; fail=1
  else
    echo "✓ $1"
  fi
  rm -f /tmp/scour_gate.$$
}
check "No shell invocation (CWE-78)"            '"/bin/(ba|z|da|k)?sh"|"-c"[,\]]|(^|[^.A-Za-z_])(system|popen)\('
check "No compiled AppleScript source"          'NSAppleScript\(source|OSAScript'
check "No privileged-escalation APIs"           'AuthorizationExecuteWithPrivileges|SMJobBless|with administrator privileges'
check "No unsafe deserialization"               'NSUnarchiver|unarchiveObject\(|NSKeyedUnarchiver\.unarchiveObject'
check "No network clients (offline-only app)"   'URLSession|NWConnection|CFStream|NSURLConnection'
check "No permanent deletes outside Remover"    'removeItem\(at|removeItem\(atPath|\brmdir\('
check "No hard-coded secrets"                   '(api[_-]?key|secret|password|token)\s*=\s*"[^"]{8,}"'

# Permanent deletion is only allowed for Scour's own temp balloon file.
if grep -RIn --include='*.swift' -E '\bunlink\(' Sources | grep -v 'Purgeable.swift' ; then
  echo "✗ unlink() used outside Purgeable.swift"; fail=1
fi

# Zero third-party dependencies.
if grep -q '\.package(' Package.swift; then echo "✗ Package.swift declares dependencies"; fail=1; else echo "✓ Zero third-party dependencies"; fi

exit $fail
