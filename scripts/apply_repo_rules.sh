#!/bin/bash
# Applies the repository rules in .github/rulesets and the recommended repo settings with the GitHub CLI.
# Run once by the repository owner, AFTER the repository is public (rulesets need a public repo or a paid plan):
#   ./scripts/apply_repo_rules.sh            # apply (creates or updates, safe to re-run)
#   ./scripts/apply_repo_rules.sh --dry-run  # show what would be sent
set -euo pipefail
cd "$(dirname "$0")/.."
DRY=0; [[ "${1:-}" == "--dry-run" ]] && DRY=1

info=$(gh repo view --json nameWithOwner,visibility,viewerPermission)
repo=$(jq -r .nameWithOwner <<<"$info")
[[ "$(jq -r .viewerPermission <<<"$info")" == "ADMIN" ]] || { echo "You need admin rights on $repo." >&2; exit 1; }
if [[ "$(jq -r .visibility <<<"$info")" != "PUBLIC" && $DRY -eq 0 ]]; then
  echo "$repo is private. Rulesets need a public repo (or GitHub Pro/Team). Make it public first, then re-run." >&2
  exit 1
fi

run() { if [[ $DRY -eq 1 ]]; then echo "+ $*" >&2; else "$@"; fi; }

echo "== Rulesets"
existing=$(gh api "repos/$repo/rulesets" --jq '.[] | "\(.name)\t\(.id)"' 2>/dev/null || true)
for f in .github/rulesets/*.json; do
  name=$(jq -r .name "$f")
  id=$(awk -F'\t' -v n="$name" '$1==n {print $2}' <<<"$existing")
  if [[ -n "$id" ]]; then echo "update $name"; run gh api -X PUT "repos/$repo/rulesets/$id" --input "$f" >/dev/null
  else echo "create $name"; run gh api -X POST "repos/$repo/rulesets" --input "$f" >/dev/null; fi
done

echo "== Repository settings"
run gh api -X PATCH "repos/$repo" \
  -F delete_branch_on_merge=true -F allow_squash_merge=true -F allow_merge_commit=false -F allow_rebase_merge=false \
  -F allow_auto_merge=false -F has_wiki=false >/dev/null
run gh api -X PATCH "repos/$repo" --input - >/dev/null <<'JSON'
{"security_and_analysis":{"secret_scanning":{"status":"enabled"},"secret_scanning_push_protection":{"status":"enabled"}}}
JSON
run gh api -X PUT "repos/$repo/private-vulnerability-reporting" >/dev/null
run gh api -X PUT "repos/$repo/vulnerability-alerts" >/dev/null
run gh api -X PUT "repos/$repo/automated-security-fixes" >/dev/null
echo "== Workflow permissions (read-only token; Actions cannot approve PRs)"
run gh api -X PUT "repos/$repo/actions/permissions/workflow" -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false >/dev/null
echo "Done. Verify under Settings > Rules > Rulesets."
