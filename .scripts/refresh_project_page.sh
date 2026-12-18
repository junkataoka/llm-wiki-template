#!/bin/bash
# Refresh (or create) $VAULT/projects/<repo>.md by injecting mechanically-
# derived sections (stack, recent commits, open issues, related sessions,
# in-repo docs, standing rules from user corrections) between HTML comment markers, without touching
# human-authored content.
#
# Usage:
#   refresh_project_page.sh <repo-path-or-name>
#   refresh_project_page.sh                          # uses $(pwd)
#
# Examples:
#   refresh_project_page.sh                          # from inside a repo
#   refresh_project_page.sh ~/projects/my-app
#   refresh_project_page.sh my-app                   # resolves under $HOME/projects/
#
# Requires: git, awk. Optional: gh (for issue list).
#
# Env overrides:
#   VAULT           defaults to $HOME/notes-md
#   PROJECTS_ROOT   defaults to $HOME/projects
#
# Idempotent. Safe to run repeatedly. Only mutates sections wrapped in
# <!-- llm-wiki:auto-start section=<name> -->...<!-- llm-wiki:auto-end section=<name> -->

set -euo pipefail

VAULT="${VAULT:-$HOME/notes-md}"
PROJECTS_ROOT="${PROJECTS_ROOT:-$HOME/projects}"

usage() {
  sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && usage 0

# --- resolve repo path ---------------------------------------------------
ARG="${1:-$(pwd)}"
if [[ -d "$ARG/.git" ]]; then
  REPO_DIR="$(cd "$ARG" && pwd)"
elif [[ -d "$PROJECTS_ROOT/$ARG/.git" ]]; then
  REPO_DIR="$PROJECTS_ROOT/$ARG"
else
  echo "error: no git repo at $ARG or $PROJECTS_ROOT/$ARG" >&2
  exit 2
fi

REPO_NAME="$(
  # Prefer git remote name (strips .git suffix). Falls back to dir basename.
  # Strips a leading dot so ~/.config → 'config' rather than the hidden
  # file '.config.md' (invisible in Obsidian/Finder by default).
  cd "$REPO_DIR"
  url="$(git remote get-url origin 2>/dev/null || true)"
  if [[ -n "$url" ]]; then
    name="$(basename "${url%.git}")"
  else
    name="$(basename "$REPO_DIR")"
  fi
  # Sanitize leading dot; empty result falls back to 'unnamed-repo'
  name="${name#.}"
  [[ -z "$name" ]] && name="unnamed-repo"
  printf '%s' "$name"
)"
OUT="$VAULT/projects/$REPO_NAME.md"
NOW="$(date +%Y-%m-%dT%H:%M)"
TODAY="$(date +%Y-%m-%d)"

# Legacy-hidden-name migration nudge (do NOT auto-move — user reviews first,
# Karpathy §XI.C human-review-permanent principle).
LEGACY_HIDDEN="$VAULT/projects/$(basename "$REPO_DIR").md"
if [[ -f "$LEGACY_HIDDEN" ]] && [[ "$LEGACY_HIDDEN" != "$OUT" ]]; then
  echo "warning: legacy hidden file exists: $LEGACY_HIDDEN" >&2
  echo "         (older refresh used dir basename; new refresh uses '$REPO_NAME')" >&2
  echo "         To migrate:  git mv '$LEGACY_HIDDEN' '$OUT'  (in $VAULT)" >&2
fi

echo "refreshing: $REPO_NAME  →  $OUT" >&2

# --- scaffold if missing ------------------------------------------------
if [[ ! -f "$OUT" ]]; then
  TEMPLATE="$VAULT/templates/project.md"
  [[ -f "$TEMPLATE" ]] || { echo "error: template missing: $TEMPLATE" >&2; exit 3; }
  mkdir -p "$(dirname "$OUT")"
  awk \
    -v name="$REPO_NAME" \
    -v date="$TODAY" \
    -v time="$(date +%H:%M)" \
    '{
      gsub(/\{\{project_name\}\}/, name);
      gsub(/\{\{date\}\}/, date);
      gsub(/\{\{time\}\}/, time);
      print
    }' "$TEMPLATE" > "$OUT"
  # Append auto sections so upsert has anchor markers to work with.
  cat >> "$OUT" <<'EOF'

<!-- llm-wiki:auto-start section=stack -->
<!-- llm-wiki:auto-end section=stack -->

<!-- llm-wiki:auto-start section=activity -->
<!-- llm-wiki:auto-end section=activity -->

<!-- llm-wiki:auto-start section=issues -->
<!-- llm-wiki:auto-end section=issues -->

<!-- llm-wiki:auto-start section=sessions -->
<!-- llm-wiki:auto-end section=sessions -->

<!-- llm-wiki:auto-start section=docs -->
<!-- llm-wiki:auto-end section=docs -->

## Run / verify

<!-- agent: exact build / run / test commands you verified, newest first: `cmd` — what it checks (YYYY-MM-DD) -->

## Recent Decisions

<!-- agent: distill decisions from git log + sessions/ here -->

## Gotchas

<!-- agent: things future-you should know about this repo -->
EOF
  echo "  scaffolded new page" >&2
fi

# --- ensure hand-written "Run / verify" section ------------------------------
# The init.sh analogue (Anthropic, "Effective harnesses for long-running
# agents"): verified commands, injected at session start with this page so
# agents don't rediscover how to build/test. Hand-written; never regenerated.
if [[ -f "$OUT" ]] && ! grep -q '^## Run / verify' "$OUT"; then
  python3 - "$OUT" <<'PY'
import sys
p = sys.argv[1]; t = open(p, encoding='utf-8').read()
sec = ("## Run / verify\n\n<!-- agent: exact build / run / test commands you verified, "
       "newest first: `cmd` — what it checks (YYYY-MM-DD) -->\n\n")
i = t.find('\n## Recent Decisions')
t = t[:i+1] + sec + t[i+1:] if i >= 0 else t.rstrip('\n') + '\n\n' + sec
open(p, 'w', encoding='utf-8').write(t)
PY
fi

# --- repair missing frontmatter (D70) -----------------------------------
# Legacy project pages predate the scaffold-with-frontmatter path. If we
# find one without opening `---`, prepend a minimal frontmatter block so
# wiki_lint.sh --strict passes. Idempotent: skips files that already have it.
if [[ -f "$OUT" ]]; then
  first_line="$(head -n 1 "$OUT" 2>/dev/null || true)"
  if [[ "$first_line" != "---" ]]; then
    tmp="$(mktemp)"
    {
      echo "---"
      echo "title: \"$REPO_NAME\""
      echo "description: Auto-refreshed project page for \`$REPO_NAME\` — read on session start."
      echo "author: ${WIKI_AUTHOR:-$(id -un)}"
      echo "tags:"
      echo "  - project"
      echo "created: \"${TODAY}T$(date +%H:%M)\""
      echo "updated: \"${TODAY}T$(date +%H:%M)\""
      echo "---"
      echo ""
      cat "$OUT"
    } > "$tmp"
    mv "$tmp" "$OUT"
    echo "  repaired missing frontmatter" >&2
  fi
fi

# --- derive stack --------------------------------------------------------
detect_stack() {
  local d="$1"; local lines=()
  [[ -f "$d/package.json" ]]     && lines+=("- Node.js — \`package.json\`")
  [[ -f "$d/pnpm-lock.yaml" ]]   && lines+=("- Package manager: pnpm")
  [[ -f "$d/yarn.lock" ]]        && lines+=("- Package manager: yarn")
  [[ -f "$d/package-lock.json" ]] && lines+=("- Package manager: npm")
  [[ -f "$d/pyproject.toml" ]]   && lines+=("- Python — \`pyproject.toml\`")
  [[ -f "$d/uv.lock" ]]          && lines+=("- Package manager: uv")
  [[ -f "$d/poetry.lock" ]]      && lines+=("- Package manager: poetry")
  [[ -f "$d/requirements.txt" ]] && lines+=("- Python — \`requirements.txt\`")
  [[ -f "$d/Cargo.toml" ]]       && lines+=("- Rust — \`Cargo.toml\`")
  [[ -f "$d/go.mod" ]]           && lines+=("- Go — \`go.mod\`")
  [[ -f "$d/Gemfile" ]]          && lines+=("- Ruby — \`Gemfile\`")
  [[ -f "$d/build.gradle" || -f "$d/build.gradle.kts" ]] && lines+=("- JVM — Gradle")
  [[ -f "$d/pom.xml" ]]          && lines+=("- JVM — Maven")
  [[ -f "$d/Dockerfile" ]]       && lines+=("- Docker — \`Dockerfile\`")
  [[ -f "$d/docker-compose.yml" || -f "$d/compose.yml" ]] && lines+=("- Docker Compose")
  [[ -f "$d/flake.nix" ]]        && lines+=("- Nix flake")
  [[ -f "$d/Makefile" ]]         && lines+=("- Makefile")
  [[ -f "$d/justfile" ]]         && lines+=("- Justfile")
  [[ -d "$d/.github/workflows" ]] && lines+=("- CI: GitHub Actions ($(ls -1 "$d/.github/workflows" 2>/dev/null | wc -l | tr -d ' ') workflows)")

  if [[ ${#lines[@]} -eq 0 ]]; then
    echo "- (no stack markers detected)"
  else
    printf '%s\n' "${lines[@]}"
  fi
}

STACK_BODY="$(detect_stack "$REPO_DIR")"

# --- recent activity -----------------------------------------------------
ACTIVITY_BODY="$(
  cd "$REPO_DIR"
  if git log -1 &>/dev/null; then
    # Escape `[[` in commit subjects → `[\[` so scraped messages do not
    # spawn broken wikilinks (L71: self-perpetuating drift from git log
    # scrape re-introduced [[concepts/mcp-hooks]] after every commit
    # even though the source file no longer contained it).
    git log --pretty=format:'- `%h` %s _(%an, %ar)_' -20 2>/dev/null \
      | sed 's/\[\[/[\\[/g' \
      || echo "- (git log failed)"
  else
    echo "- (no commits yet)"
  fi
)"

# --- open issues via gh --------------------------------------------------
ISSUES_BODY="$(
  cd "$REPO_DIR"
  if command -v gh >/dev/null 2>&1 && git remote get-url origin >/dev/null 2>&1; then
    gh issue list --limit 10 --json number,title,labels \
      --template '{{range .}}- #{{.number}} {{.title}}{{if .labels}} `{{range $i,$l := .labels}}{{if $i}},{{end}}{{$l.name}}{{end}}`{{end}}
{{end}}' 2>/dev/null || echo "- (gh issue list unavailable)"
  else
    echo "- (no gh CLI or no origin remote)"
  fi
)"
# gh may print nothing if there are no issues; normalize
[[ -z "${ISSUES_BODY// }" ]] && ISSUES_BODY="- (no open issues)"

# --- related sessions ----------------------------------------------------
SESSIONS_BODY="$(
  if [[ -d "$VAULT/sessions" ]]; then
    { grep -lE "^repo:[[:space:]]+\"?${REPO_NAME}\"?[[:space:]]*\$" "$VAULT"/sessions/*.md 2>/dev/null || true; } \
      | sort -r | head -10 \
      | while read -r f; do
          base="$(basename "$f" .md)"
          title="$(awk -F'"' '/^title:/ { print $2; exit }' "$f")"
          [[ -z "$title" ]] && title="$base"
          echo "- [[sessions/$base|$title]]"
        done
  fi
)"
[[ -z "${SESSIONS_BODY// }" ]] && SESSIONS_BODY="- (no linked sessions yet)"

# --- in-repo docs --------------------------------------------------------
# Scans $REPO_DIR/docs/ for markdown files (recursive, respects .gitignore
# when git is available). Emits one bullet per file with the first H1 as
# label, or the humanized basename when no H1 is present. Sorted by mtime
# desc so recently-changed docs surface first. Files inside dot-dirs
# (e.g. docs/.trash/) are excluded.
detect_docs() {
  local d="$1"
  local docs_dir="$d/docs"
  [[ -d "$docs_dir" ]] || { echo "- (no docs/ folder in repo)"; return; }

  local files=()
  if command -v git >/dev/null 2>&1 && git -C "$d" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    # Tracked + untracked-not-ignored markdown files under docs/.
    while IFS= read -r rel; do
      [[ -z "$rel" ]] && continue
      files+=("$d/$rel")
    done < <(
      cd "$d" && \
      { git ls-files -- 'docs/*.md' 'docs/**/*.md' 2>/dev/null; \
        git ls-files --others --exclude-standard -- 'docs/*.md' 'docs/**/*.md' 2>/dev/null; } \
      | sort -u
    )
  else
    while IFS= read -r f; do files+=("$f"); done < <(
      find "$docs_dir" -type f -name '*.md' -not -path '*/.*' 2>/dev/null
    )
  fi

  [[ ${#files[@]} -eq 0 ]] && { echo "- (no markdown files under docs/)"; return; }

  # Sort by mtime desc. macOS stat uses -f, GNU stat uses -c.
  # Use an array so the format flag stays as a single argv element.
  local stat_flag stat_fmt
  if stat -f '%m' /dev/null >/dev/null 2>&1; then
    stat_flag='-f'; stat_fmt='%m %N'
  else
    stat_flag='-c'; stat_fmt='%Y %n'
  fi

  printf '%s\0' "${files[@]}" \
    | xargs -0 stat "$stat_flag" "$stat_fmt" 2>/dev/null \
    | sort -rn \
    | awk '{ $1=""; sub(/^ /, ""); print }' \
    | while IFS= read -r f; do
        local rel title base
        rel="${f#$d/}"
        title="$(awk '/^# / { sub(/^# +/, ""); print; exit }' "$f" 2>/dev/null)"
        if [[ -z "$title" ]]; then
          base="$(basename "$f" .md)"
          # Humanize: underscores/dashes → spaces
          title="${base//_/ }"
          title="${title//-/ }"
        fi
        echo "- \`$rel\` — $title"
      done
}

DOCS_BODY="$(detect_docs "$REPO_DIR")"

# --- standing rules ------------------------------------------------------
# User corrections harvested by wiki_curate.sh into each session's
# "## Corrections" section, aggregated per repo (dedup, repeat count, newest
# first). Injected at session start via this page so agents stop repeating
# mistakes. Promote durable ones into the repo's own instructions.
RULES_BODY="$(python3 - "$VAULT/sessions" "$REPO_NAME" <<'PY' 2>/dev/null
import os, re, sys, glob, collections
d, repo = sys.argv[1], sys.argv[2]
seen = collections.OrderedDict()
for p in sorted(glob.glob(os.path.join(d, '*.md')), reverse=True):
    t = open(p, encoding='utf-8', errors='replace').read()
    m = re.match(r'^---\n(.*?)\n---\n', t, re.S)
    if not m: continue
    r = re.search(r'^repo:\s*"?([^"\n]*)"?', m.group(1), re.M)
    if not r or r.group(1).strip().split('/')[-1] != repo: continue
    if re.search(r'^status:\s*archived', m.group(1), re.M): continue
    c = re.search(r'^## Corrections\s*\n(.*?)(?=^## |\Z)', t[m.end():], re.S | re.M)
    if not c: continue
    for b in re.findall(r'^- (.+)$', c.group(1), re.M):
        b = b.strip()
        if not b or b.lower().strip('. ()') in ('none', 'n/a'): continue
        k = re.sub(r'[^a-z0-9]+', ' ', b.lower()).strip()
        if k in seen: seen[k][1] += 1
        else: seen[k] = [b, 1, os.path.basename(p)[:-3]]
rows = sorted(seen.values(), key=lambda x: -x[1])[:12]
for b, n, src in rows:
    print(f'- {b} _({"×%d, " % n if n > 1 else ""}[[sessions/{src}]])_')
PY
)"
[[ -z "${RULES_BODY// }" ]] && RULES_BODY="- (none yet — wiki_curate.sh harvests user corrections from curated sessions)"

# --- upsert helper -------------------------------------------------------
# Writes body to a temp file so awk can slurp multiline content safely.
upsert_section() {
  local file="$1" section="$2" heading="$3" body="$4"
  local start="<!-- llm-wiki:auto-start section=$section -->"
  local end="<!-- llm-wiki:auto-end section=$section -->"

  if ! grep -qF "$start" "$file"; then
    printf '\n%s\n%s\n' "$start" "$end" >> "$file"
  fi

  local body_file
  body_file="$(mktemp)"
  printf '%s\n' "$body" > "$body_file"

  awk \
    -v start="$start" \
    -v end="$end" \
    -v heading="$heading" \
    -v body_file="$body_file" \
    -v now="$NOW" \
    '
    BEGIN { inside = 0 }
    index($0, start) {
      print
      print ""
      print "## " heading
      print ""
      while ((getline line < body_file) > 0) print line
      close(body_file)
      print ""
      print "_last refreshed: " now "_"
      inside = 1
      next
    }
    index($0, end) { inside = 0; print ""; print; next }
    !inside        { print }
    ' "$file" > "$file.tmp" && mv "$file.tmp" "$file"
  rm -f "$body_file"
}

upsert_section "$OUT" "stack"    "Stack"             "$STACK_BODY"
upsert_section "$OUT" "activity" "Recent Activity"   "$ACTIVITY_BODY"
upsert_section "$OUT" "issues"   "Open Issues"       "$ISSUES_BODY"
upsert_section "$OUT" "sessions" "Related Sessions"  "$SESSIONS_BODY"
upsert_section "$OUT" "docs"     "Documents"         "$DOCS_BODY"
upsert_section "$OUT" "rules"    "Standing rules (from your corrections)" "$RULES_BODY"

# Bump top-level updated: field
if grep -q '^updated:' "$OUT"; then
  awk -v now="$NOW" '/^updated:/ && !done { print "updated: \"" now "\""; done=1; next } { print }' "$OUT" > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"
fi

echo "$OUT"
