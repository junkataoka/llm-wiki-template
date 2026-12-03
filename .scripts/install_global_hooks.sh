#!/usr/bin/env bash
# install_global_hooks.sh — register the wiki's Copilot CLI hooks
# (sessionStart / sessionEnd / preCompact) in ~/.copilot/hooks/llm-wiki.json.
#
# Usage: install_global_hooks.sh [--uninstall]
# Wiki root: $LLM_WIKI_ROOT, default ~/notes-md.

set -euo pipefail
WIKI="${LLM_WIKI_ROOT:-$HOME/notes-md}"
OUT="$HOME/.copilot/hooks/llm-wiki.json"

if [ "${1:-}" = "--uninstall" ]; then
  rm -f "$OUT" && echo "removed $OUT"; exit 0
fi
[ -x "$WIKI/.scripts/hook_session_start.sh" ] || { echo "wiki not found at $WIKI" >&2; exit 1; }

hook() { # name timeout
  printf '      {\n        "type": "command",\n        "bash": "%s",\n        "powershell": "bash %s",\n        "cwd": ".",\n        "timeoutSec": %s\n      }' \
    "$WIKI/.scripts/$1" "$WIKI/.scripts/$1" "$2"
}

mkdir -p "$(dirname "$OUT")"
{
  printf '{\n  "version": 1,\n  "hooks": {\n'
  printf '    "sessionStart": [\n%s\n    ],\n' "$(hook hook_session_start.sh 5)"
  printf '    "sessionEnd": [\n%s\n    ],\n' "$(hook hook_session_end.sh 10)"
  printf '    "preCompact": [\n%s\n    ]\n' "$(hook hook_pre_compact.sh 5)"
  printf '  }\n}\n'
} > "$OUT.tmp"
python3 -m json.tool "$OUT.tmp" >/dev/null
mv "$OUT.tmp" "$OUT"
echo "installed $OUT (wiki: $WIKI)"
