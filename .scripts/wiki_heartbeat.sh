#!/usr/bin/env bash
# wiki_heartbeat.sh — dead-loop detector for local scheduled jobs.
#
# Why: the deterministic evaluator crashed on every run for 110 days
# (2026-07-05 → 2026-10-26) and nothing surfaced it. Output-file mtimes
# are a weak signal (other jobs touch queue.md / verdicts.md).
#
# Usage:
#   wiki_heartbeat.sh run <job> <max_age_hours> -- <cmd...>
#       Runs cmd, writes .audit/heartbeat/<job> = "<epoch> <exit> <max_age_h>",
#       propagates cmd's exit code.
#   wiki_heartbeat.sh check [--quiet]
#       Prints one line per job that is STALE (older than max_age) or FAILED
#       (last exit != 0). Exit 1 if any problem, 0 otherwise. --quiet prints
#       problems only (default prints OK lines too).
#
# Heartbeats are local runtime state (.audit/ is gitignored).

set -u
WIKI_ROOT="${LLM_WIKI_ROOT:-$HOME/notes-md}"
HB_DIR="$WIKI_ROOT/.audit/heartbeat"
mkdir -p "$HB_DIR"

case "${1:-}" in
  run)
    job="${2:?job}"; max_h="${3:?max_age_hours}"; shift 3
    [ "${1:-}" = "--" ] && shift
    "$@"
    rc=$?
    printf '%s %s %s\n' "$(date +%s)" "$rc" "$max_h" > "$HB_DIR/$job"
    exit "$rc"
    ;;
  check)
    quiet=0; [ "${2:-}" = "--quiet" ] && quiet=1
    now=$(date +%s); bad=0
    for f in "$HB_DIR"/*; do
      [ -f "$f" ] || continue
      read -r ts rc max_h < "$f" || continue
      job=$(basename "$f")
      age_h=$(( (now - ts) / 3600 ))
      if [ "$rc" != "0" ]; then
        echo "FAILED  $job (exit $rc, ${age_h}h ago) — see /tmp/wiki-*.log"; bad=1
      elif [ "$age_h" -gt "$max_h" ]; then
        echo "STALE   $job (last ok ${age_h}h ago, expected ≤${max_h}h) — scheduler not firing? (install_schedules.sh --status)"; bad=1
      elif [ "$quiet" -eq 0 ]; then
        echo "OK      $job (${age_h}h ago)"
      fi
    done
    exit "$bad"
    ;;
  *)
    sed -n 2,17p "$0"; exit 2 ;;
esac
