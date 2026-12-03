#!/usr/bin/env bash
# install_hooks.sh — install ~/notes-md/.githooks/ as the git-hooks path for a repo.
#
# Loop Engineering §III.C: state should refresh automatically at natural
# transition points. `git commit` is such a point. Instead of copying hook
# files (which drift), point `core.hooksPath` at our canonical dir.
#
# Usage:
#   cd /path/to/repo
#   ~/notes-md/.scripts/install_hooks.sh
#
#   # or, install globally for all new clones:
#   ~/notes-md/.scripts/install_hooks.sh --global
#
# Uninstall:
#   git config --unset core.hooksPath
#   # or --global equivalent

set -euo pipefail

HOOKS_DIR="$HOME/notes-md/.githooks"
SCOPE="local"

for arg in "$@"; do
  case "$arg" in
    --global) SCOPE="global" ;;
    -h|--help)
      grep '^#' "$0" | sed 's/^# \{0,1\}//' | head -20
      exit 0
      ;;
  esac
done

if [ ! -d "$HOOKS_DIR" ]; then
  echo "hooks dir missing: $HOOKS_DIR"
  exit 1
fi

# Ensure all hook files are executable.
find "$HOOKS_DIR" -maxdepth 1 -type f -exec chmod +x {} \;

if [ "$SCOPE" = "global" ]; then
  git config --global core.hooksPath "$HOOKS_DIR"
  echo "installed globally: core.hooksPath = $HOOKS_DIR"
  echo "  effect: applies to newly-cloned repos AND any repo without its own"
  echo "          local core.hooksPath override."
else
  if ! git rev-parse --git-dir >/dev/null 2>&1; then
    echo "not in a git repo — run from inside a repo, or use --global"
    exit 1
  fi
  git config core.hooksPath "$HOOKS_DIR"
  echo "installed locally in $(git rev-parse --show-toplevel):"
  echo "  core.hooksPath = $HOOKS_DIR"
fi

echo
echo "installed hooks:"
find "$HOOKS_DIR" -maxdepth 1 -type f -exec basename {} \; | sed 's/^/  /'
echo
echo "test with a no-op commit:"
echo "  git commit --allow-empty -m 'test hooks'"
echo "  tail /tmp/wiki-post-commit.log"
