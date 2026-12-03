#!/usr/bin/env bash
# install.sh — drop-in installer for the Loop Engineering starter kit
#
# Copies AGENTS.md, docs/decisions/, .githooks/post-commit, and the
# optional evaluator workflow into the CURRENT git repo. Idempotent:
# safe to re-run; refuses to overwrite existing files.
#
# Usage (from the repo you want to install into):
#   bash /path/to/starter-kit-single-repo/install.sh
#
# Or one-shot from a URL (adjust to your fork):
#   curl -sSL <URL>/install.sh | bash
#
# Retract path (uninstall):
#   rm AGENTS.md                                # (only if you didn't already have one)
#   rm -rf docs/decisions
#   rm .githooks/post-commit
#   rm .github/workflows/adr-evaluator.yml*
#   git config --unset core.hooksPath
#   # Optionally: remove '.wiki/' from .gitignore
set -euo pipefail

# ---------------------------------------------------------------------------
# Resolve source dir (where this script lives)
# ---------------------------------------------------------------------------
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# ---------------------------------------------------------------------------
# Verify we're inside a git repo (target)
# ---------------------------------------------------------------------------
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "ERROR: install.sh must be run from inside a git repository." >&2
    echo "       cd into your project first, then re-run." >&2
    exit 1
fi

TARGET=$(git rev-parse --show-toplevel)
cd "$TARGET"

echo "Installing Loop Engineering starter kit into:"
echo "  $TARGET"
echo ""

# ---------------------------------------------------------------------------
# Helper: copy_if_absent SRC DEST
# ---------------------------------------------------------------------------
copy_if_absent() {
    local src="$1"
    local dest="$2"
    if [ -e "$dest" ]; then
        echo "  skip: $dest (already exists — leaving your version untouched)"
        return 0
    fi
    mkdir -p "$(dirname "$dest")"
    cp "$src" "$dest"
    echo "  add:  $dest"
}

copy_dir_if_absent() {
    local src_dir="$1"
    local dest_dir="$2"
    mkdir -p "$dest_dir"
    for f in "$src_dir"/*; do
        [ -e "$f" ] || continue
        local name
        name=$(basename "$f")
        copy_if_absent "$f" "$dest_dir/$name"
    done
}

# ---------------------------------------------------------------------------
# 1. AGENTS.md
# ---------------------------------------------------------------------------
echo "==> AGENTS.md"
if [ -e "$TARGET/AGENTS.md" ]; then
    echo "  skip: AGENTS.md (already exists)"
    echo "  note: consider merging in the Loop 1/2/3 sections from:"
    echo "        $SCRIPT_DIR/AGENTS.md"
else
    cp "$SCRIPT_DIR/AGENTS.md" "$TARGET/AGENTS.md"
    echo "  add:  AGENTS.md"
    echo "  TODO: fill in the <TODO> placeholders (project name, stack, etc.)"
fi
echo ""

# ---------------------------------------------------------------------------
# 2. docs/decisions/
# ---------------------------------------------------------------------------
echo "==> docs/decisions/"
copy_dir_if_absent "$SCRIPT_DIR/docs/decisions" "$TARGET/docs/decisions"
echo ""

# ---------------------------------------------------------------------------
# 3. .githooks/post-commit + core.hooksPath wiring
# ---------------------------------------------------------------------------
echo "==> .githooks/post-commit"
copy_if_absent "$SCRIPT_DIR/.githooks/post-commit" "$TARGET/.githooks/post-commit"
chmod +x "$TARGET/.githooks/post-commit" 2>/dev/null || true

CURRENT_HOOKS=$(git config --get core.hooksPath 2>/dev/null || echo "")
if [ "$CURRENT_HOOKS" = ".githooks" ]; then
    echo "  ok:   core.hooksPath already = .githooks"
elif [ -n "$CURRENT_HOOKS" ]; then
    echo "  warn: core.hooksPath is set to '$CURRENT_HOOKS' (not .githooks)"
    echo "        Not overwriting. To wire manually:"
    echo "          git config core.hooksPath .githooks"
else
    git config core.hooksPath .githooks
    echo "  set:  core.hooksPath = .githooks"
fi
echo ""

# ---------------------------------------------------------------------------
# 4. .wiki/ session log dir + .gitignore
# ---------------------------------------------------------------------------
echo "==> .wiki/ (local session log)"
mkdir -p "$TARGET/.wiki/sessions"
touch "$TARGET/.wiki/.keep"

GITIGNORE="$TARGET/.gitignore"
if [ ! -e "$GITIGNORE" ]; then
    printf '.wiki/\n' > "$GITIGNORE"
    echo "  add:  .gitignore (with .wiki/)"
elif ! grep -qxF '.wiki/' "$GITIGNORE" && ! grep -qxF '.wiki' "$GITIGNORE"; then
    printf '\n# Loop Engineering local session log (post-commit hook)\n.wiki/\n' >> "$GITIGNORE"
    echo "  add:  .wiki/ appended to .gitignore"
else
    echo "  ok:   .wiki/ already in .gitignore"
fi
echo ""

# ---------------------------------------------------------------------------
# 5. Optional: evaluator workflow (as .example, don't auto-activate)
# ---------------------------------------------------------------------------
echo "==> .github/workflows/adr-evaluator.yml.example (optional)"
copy_if_absent \
    "$SCRIPT_DIR/.github/workflows/adr-evaluator.yml.example" \
    "$TARGET/.github/workflows/adr-evaluator.yml.example"
echo ""

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
cat <<'EOF'
─────────────────────────────────────────────────────────────
Install complete.

Next steps:
  1. Open AGENTS.md and fill in the <TODO> placeholders.
  2. Read docs/decisions/README.md to learn the ADR workflow.
  3. Make a commit — the post-commit hook should file a note
     under .wiki/sessions/ (gitignored; local to your clone).
  4. (Optional) Activate the ADR evaluator:
       a. mv .github/workflows/adr-evaluator.yml.example \
             .github/workflows/adr-evaluator.yml
       b. Edit the "Call evaluator" step for your model provider.
       c. Add EVALUATOR_API_KEY as a repo secret.

To uninstall, see the header of install.sh for the retract path.
─────────────────────────────────────────────────────────────
EOF
