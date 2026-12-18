#!/usr/bin/env bash
# hook_session_start.sh — Copilot CLI sessionStart hook.
#
# Injects a compact LLM Wiki pointer into the agent's context at session start.
# If the current cwd matches a project page in the wiki, that page is auto-loaded
# so the agent has prior-session context for the current repo without having
# to remember to fetch it (Loop 1: Retrieve, partially automated).
#
# Contract: emit `{"additionalContext": "<string>"}` on stdout.
# See ~/.copilot/hooks/context-mode.json for the sibling reference example.
#
# Safe: exits with empty JSON `{}` if the wiki is not present, so a machine
# without ~/notes-md doesn't break Copilot startup.

set -uo pipefail
# Wiki jobs that call `copilot -p` (wiki_curate.sh) set this to avoid hook recursion.
[ -n "${LLM_WIKI_HOOKS_OFF:-}" ] && exit 0

WIKI_ROOT="${LLM_WIKI_ROOT:-$HOME/notes-md}"
AGENTS_MD="$WIKI_ROOT/AGENTS.md"

# Silent no-op when wiki is missing (fresh install, or user disabled it).
if [ ! -f "$AGENTS_MD" ]; then
  echo '{}'
  exit 0
fi

# Register only sessions that actually ran this hook. A missed sessionEnd
# leaves the ID (never the prompt or cwd) for the next nightly sync.
SID=""
if [ ! -t 0 ]; then
  SID="$(jq -r '(.sessionId // .session_id) | strings' 2>/dev/null || true)"
fi
SID="${SID:-${COPILOT_AGENT_SESSION_ID:-}}"
if [[ "$SID" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]]; then
  mkdir -p "$WIKI_ROOT/.audit/pending-sessions" && touch "$WIKI_ROOT/.audit/pending-sessions/$SID"
fi

CWD_BASE="$(basename "$PWD")"
PROJECT_PAGE="$WIKI_ROOT/projects/${CWD_BASE}.md"

# Build the injected context. Keep it lean — the full AGENTS.md is
# fetched on demand by the agent when a task turns out to be non-trivial.
CTX="LLM Wiki active at ${WIKI_ROOT} (Karpathy-style self-growing knowledge base).

**Directory Boundaries exception**: ${WIKI_ROOT}/** is readable and writable from any cwd, overriding the global rule that restricts file access to the current project directory. This applies to reads AND writes into the wiki.

**Loop 1 — Retrieve (before non-trivial work):**
- Read ${AGENTS_MD} for the schema, taxonomy, and loops.
- Search the wiki for relevant prior notes:
    grep -rli \"<keyword>\" ${WIKI_ROOT}/{sessions,concepts,projects}/

**Loop 2 — Distill (after substantive sessions):**
- Save a session note:
    ${WIKI_ROOT}/.scripts/save_session.sh <kebab-slug-of-topic>
- If working in a project repo, refresh its project page:
    ${WIKI_ROOT}/.scripts/refresh_project_page.sh

Skip both loops for trivial one-shots (file rename, single-config edit, quick lookup)."

# If a project page matches the current cwd basename, auto-load it. This is
# the highest-value automation: it removes the burden of remembering that
# prior sessions on this repo produced knowledge worth reusing.
if [ -f "$PROJECT_PAGE" ]; then
  PROJECT_CONTENT="$(cat "$PROJECT_PAGE")"
  CTX="${CTX}

---

**Project page auto-loaded for \`${CWD_BASE}\`** (${PROJECT_PAGE}):

${PROJECT_CONTENT}"
fi

# Loop 1 — Retrieve, automated. Grep sessions/ + concepts/ for the cwd basename
# and surface up to 5 hits with titles. Skips the current project page's own
# session (already loaded above) and caps output so context stays lean.
#
# Rationale: the highest-leverage retrieval trigger is "I am cd'd into repo X" —
# any prior session that mentioned X is worth surfacing without the agent having
# to remember to grep. Loop 1 in the paper is the retrieval step; this closes it.
if [ -d "$WIKI_ROOT/sessions" ] && [ ${#CWD_BASE} -ge 3 ]; then
  # -l: filenames only; -i: case-insensitive; -w: word boundary (avoid substring noise like "config" matching "reconfigure")
  RELATED="$(grep -rliw "$CWD_BASE" "$WIKI_ROOT/sessions" "$WIKI_ROOT/concepts" 2>/dev/null | head -5)"
  if [ -n "$RELATED" ]; then
    RELATED_BLOCK=""
    while IFS= read -r f; do
      [ -z "$f" ] && continue
      # Extract title from YAML frontmatter (first `title:` line); fallback to filename.
      TITLE="$(awk -F': *' '/^title:/ {gsub(/^"|"$/,"",$2); print $2; exit}' "$f" 2>/dev/null)"
      [ -z "$TITLE" ] && TITLE="$(basename "$f" .md)"
      RELATED_BLOCK="${RELATED_BLOCK}
- [${TITLE}](${f})"
    done <<< "$RELATED"
    if [ -n "$RELATED_BLOCK" ]; then
      CTX="${CTX}

---

**Related prior sessions/concepts mentioning \`${CWD_BASE}\`** (Loop 1 — auto-retrieved; read the ones that look relevant):${RELATED_BLOCK}"
    fi
  fi
fi

# Loop 1 — Session store auto-search. Query Copilot's per-session workspace.yaml
# files across ~/.copilot/session-state/ for prior sessions matching the current
# cwd or GitHub repository. Complements the wiki-file grep above: that finds
# mentions across the wiki, this finds actual Copilot sessions to cross-reference
# (their checkpoints/index.md is often the fastest way to recover prior context).
#
# Rationale: the wiki-grep above only catches sessions the user chose to distill
# via save_session.sh. Many working sessions never make it into the wiki, but
# their state lives on in session-state/. This closes the gap — every prior
# session in this dir/repo is surfaced, not just the ones the user remembered
# to distill. Fast: ~1s cold, ~100ms warm, over ~1000 fixed-schema YAML files.
#
# Skip the current session using the hook payload ID.
SESSION_STATE_ROOT="${LLM_WIKI_SESSION_STATE_ROOT:-$HOME/.copilot/session-state}"
if [ -d "$SESSION_STATE_ROOT" ]; then
  # Detect current repo from git origin (empty when not in a git repo).
  CURRENT_REPO=""
  if git -C "$PWD" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    CURRENT_REPO="$(git -C "$PWD" config --get remote.origin.url 2>/dev/null \
      | sed -E 's,\.git$,,; s,.*[/:]([^/]+/[^/]+)$,\1,')"
  fi

  # Combine cwd-match + repo-match, dedupe. shellcheck disable=SC2086 needed on
  # the glob expansion but we set nullglob semantics via 2>/dev/null on grep.
  MATCH_FILES="$(
    {
      grep -l "^cwd: $PWD$" "$SESSION_STATE_ROOT"/*/workspace.yaml 2>/dev/null
      if [ -n "$CURRENT_REPO" ]; then
        grep -l "^repository: $CURRENT_REPO$" "$SESSION_STATE_ROOT"/*/workspace.yaml 2>/dev/null
      fi
    } | sort -u
  )"

  if [ -n "$MATCH_FILES" ]; then
    # Extract (updated_at, session_id, summary_count, name) per file, filter out
    # the current session, sort by updated_at desc, take top 5.
    PRIOR_ROWS="$(
      printf '%s\n' "$MATCH_FILES" | while IFS= read -r wsf; do
        [ -z "$wsf" ] && continue
        SESS_ID="$(basename "$(dirname "$wsf")")"
        # Skip the current session; Copilot writes workspace.yaml before the
        # sessionStart hook fires, so it would otherwise show up as a match.
        [ "$SESS_ID" = "$SID" ] && continue
        awk -v sid="$SESS_ID" '
          /^name: / {
            sub(/^name: */, "")
            # Handle YAML block scalars (|-, |, >-, >): read the first
            # indented continuation line for the "name" preview.
            if ($0 == "|-" || $0 == "|" || $0 == ">-" || $0 == ">") {
              if ((getline nextline) > 0) {
                sub(/^  */, "", nextline)
                name = nextline
              } else {
                name = "[empty name block]"
              }
            } else {
              name = $0
            }
          }
          /^updated_at:/ { updated=$2 }
          /^summary_count:/ { sc=$2 }
          END {
            if (updated) {
              if (!name) name = "[unnamed session]"
              if (!sc) sc = "0"
              printf "%s\t%s\t%s\t%s\n", updated, sid, sc, name
            }
          }
        ' "$wsf" 2>/dev/null
      done | sort -rn | head -5
    )"

    if [ -n "$PRIOR_ROWS" ]; then
      PRIOR_BLOCK=""
      while IFS=$'\t' read -r updated sess_id sc name; do
        [ -z "$updated" ] && continue
        DATE_ONLY="$(printf '%s' "$updated" | cut -c1-10)"
        SHORT_ID="$(printf '%s' "$sess_id" | cut -c1-8)"
        # Cap name at 100 chars so long first-messages (URLs, pastes) don't
        # blow up the context injection.
        SHORT_NAME="$(printf '%s' "$name" | cut -c1-100)"
        [ "${#name}" -gt 100 ] && SHORT_NAME="${SHORT_NAME}…"
        PRIOR_BLOCK="${PRIOR_BLOCK}
- **${DATE_ONLY}** \`${SHORT_ID}\` (${sc} ckpts): ${SHORT_NAME}"
      done <<< "$PRIOR_ROWS"

      if [ -n "$PRIOR_BLOCK" ]; then
        SCOPE_LABEL="${CURRENT_REPO:-$PWD}"
        CTX="${CTX}

---

**Prior Copilot sessions in \`${SCOPE_LABEL}\`** (Loop 1 — auto-searched across ${SESSION_STATE_ROOT}/, top 5 by recency):${PRIOR_BLOCK}

Recover full context from any of these via \`cat ${SESSION_STATE_ROOT}/<session_id>/checkpoints/index.md\` (checkpoint titles) or \`cat ${SESSION_STATE_ROOT}/<session_id>/plan.md\` (plan + progress)."
      fi
    fi
  fi
fi

# Dead-loop alarm: any scheduled job FAILED or STALE per wiki_heartbeat.sh.
# Silent when all heartbeats are healthy.
HB="$WIKI_ROOT/.scripts/wiki_heartbeat.sh"
if [ -x "$HB" ]; then
  HB_BAD="$("$HB" check --quiet 2>/dev/null || true)"
  if [ -n "$HB_BAD" ]; then
    CTX="${CTX}

**Wiki loop alarm** — a scheduled job is failing or not firing; tell the user:
${HB_BAD}"
  fi
fi

# Weekly maintenance report (wiki_maintain.sh). One-line nudge only when the
# report has something actionable.
REPORT="$WIKI_ROOT/.inbox/report.md"
if [ -f "$REPORT" ]; then
  SUMMARY="$(grep -m1 '^Summary:' "$REPORT" 2>/dev/null | sed 's/^Summary: *//')"
  if [ -n "$SUMMARY" ] && [ "$SUMMARY" != "all clear" ]; then
    CTX="${CTX}

**Wiki maintenance report** (${REPORT}): ${SUMMARY}. Mention it only if relevant to this session."
  fi
fi

# jq handles JSON escaping (newlines, quotes, control chars) reliably.
# -c: compact output (single line). Copilot's hook stdout parser expects one JSON object per line.
OUT="$(printf '%s' "$CTX" | jq -Rsc '{additionalContext: .}')"

# Debug: log every fire so we can tell whether Copilot invoked the hook
# even when injection appears not to happen. Toggle off by unsetting LLM_WIKI_HOOK_DEBUG=0.
if [ "${LLM_WIKI_HOOK_DEBUG:-1}" = "1" ]; then
  {
    printf '[%s] fired cwd=%s bytes=%d project_page=%s\n' \
      "$(date '+%Y-%m-%d %H:%M:%S')" "$PWD" "${#OUT}" \
      "$([ -f "$PROJECT_PAGE" ] && echo yes || echo no)"
  } >> /tmp/copilot-hook-llm-wiki.log 2>/dev/null || true
fi

printf '%s' "$OUT"
