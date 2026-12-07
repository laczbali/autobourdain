#!/usr/bin/env bash
# Stop hook: when a turn changes files that documentation.html describes, but
# not documentation.html itself, send Claude back to update it - or to say why
# no update is needed.
#
# It compares against the state at the last stop, kept in .git/, so a change is
# raised once: after an update, or after one explanation, it passes until the
# watched files change again.

set -euo pipefail

input=$(cat)
cd "${CLAUDE_PROJECT_DIR:-.}"
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

# Files whose changes the page has to follow.
WATCHED=(
  apps/api/src/db/schema.ts
  apps/api/migrations
  apps/api/src/index.ts
  apps/api/src/auth.ts
  apps/api/src/ai
  wrangler.jsonc
  .dev.vars.example
  package.json
  packages/shared/src/ai.ts
  packages/shared/src/preferences.ts
  packages/shared/src/roles.ts
)
DOCS=(documentation.html)

# A fingerprint of the uncommitted state of some paths, untracked files included.
fingerprint() {
  {
    git diff HEAD -- "$@"
    git ls-files --others --exclude-standard -- "$@" | while IFS= read -r f; do
      printf '%s ' "$f"
      git hash-object -- "$f"
    done
  } | shasum | cut -d' ' -f1
}

state=$(git rev-parse --git-path claude-docs-check)
watched=$(fingerprint "${WATCHED[@]}")
docs=$(fingerprint "${DOCS[@]}")
empty=$(printf '' | shasum | cut -d' ' -f1)

prev_watched=""
prev_docs=""
if [ -f "$state" ]; then
  read -r prev_watched prev_docs <"$state" || true
fi

save() { printf '%s %s\n' "$watched" "$docs" >"$state"; }

# Nothing watched is changed, nothing new since the last stop, or the page
# changed along with it.
if [ "$watched" = "$empty" ] || [ "$watched" = "$prev_watched" ] || [ "$docs" != "$prev_docs" ]; then
  save
  exit 0
fi

# Second stop in a row: Claude has had its chance to update or explain.
if [ "$(jq -r '.stop_hook_active // false' <<<"$input")" = "true" ]; then
  save
  exit 0
fi

changed=$(
  {
    git diff HEAD --name-only -- "${WATCHED[@]}"
    git ls-files --others --exclude-standard -- "${WATCHED[@]}"
  } | sort -u | paste -sd ',' - | sed 's/,/, /g'
)

jq -n --arg files "$changed" '{
  decision: "block",
  reason: ("These changed files are described in documentation.html, which was not updated this turn: " + $files + ". Update the matching parts of documentation.html (architecture nodes, edges and flows; routes; vars and secrets; commands; tables, columns and migrations), or tell the user why no update is needed.")
}'
