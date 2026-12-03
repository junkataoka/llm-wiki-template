#!/usr/bin/env bash
# install_schedules.sh — the ONLY local scheduler for the wiki (v2, launchd).
#
# launchd (not cron) because it runs missed jobs on wake — a laptop that is
# asleep at 23:30 still gets its digest + autosync. Every job runs through
# wiki_heartbeat.sh so failures surface in wiki_maintain's report and the
# sessionStart hook.
#
# Jobs:
#   com.<user>.wiki-nightly   daily 23:30  daily_digest.sh → wiki_autocommit.sh
#   com.<user>.wiki-weekly    Sun   03:00  wiki_curate.sh → wiki_autofix.sh → wiki_maintain.sh (rewrites .inbox/report.md)
#
# Usage: install_schedules.sh [--install|--uninstall|--status]   (default --status)
# --install also unloads + removes any legacy com.<user>.wiki-* agents.

set -u
WIKI="${LLM_WIKI_ROOT:-$HOME/notes-md}"
LA="$HOME/Library/LaunchAgents"
HB="$WIKI/.scripts/wiki_heartbeat.sh"
JOBS=(wiki-nightly wiki-weekly)
PFX="com.${WIKI_LABEL_USER:-$(id -un)}"   # launchd label prefix

plist() { # label schedule-dict command log
  cat <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$PFX.$1</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>-c</string><string>$3</string></array>
  <key>StartCalendarInterval</key>$2
  <key>EnvironmentVariables</key><dict><key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string></dict>
  <key>StandardOutPath</key><string>$4</string>
  <key>StandardErrorPath</key><string>$4</string>
</dict></plist>
P
}

install() {
  mkdir -p "$LA"
  for f in "$LA"/$PFX.wiki-*.plist; do
    [ -f "$f" ] || continue
    l=$(basename "$f" .plist)
    launchctl bootout "gui/$(id -u)/$l" 2>/dev/null || launchctl unload "$f" 2>/dev/null
    rm -f "$f"; echo "removed $l"
  done
  plist wiki-nightly '<dict><key>Hour</key><integer>23</integer><key>Minute</key><integer>30</integer></dict>' \
    "date; $HB run digest 50 -- $WIKI/.scripts/daily_digest.sh; $HB run autosync 50 -- $WIKI/.scripts/wiki_autocommit.sh" \
    /tmp/wiki-nightly.log > "$LA/$PFX.wiki-nightly.plist"
  plist wiki-weekly '<dict><key>Weekday</key><integer>0</integer><key>Hour</key><integer>3</integer><key>Minute</key><integer>0</integer></dict>' \
    "date; $HB run curate 200 -- $WIKI/.scripts/wiki_curate.sh --limit 15; $HB run autofix 200 -- $WIKI/.scripts/wiki_autofix.sh; $HB run maintain 200 -- $WIKI/.scripts/wiki_maintain.sh" \
    /tmp/wiki-weekly.log > "$LA/$PFX.wiki-weekly.plist"
  for j in "${JOBS[@]}"; do
    plutil -lint -s "$LA/$PFX.$j.plist" || exit 1
    launchctl bootstrap "gui/$(id -u)" "$LA/$PFX.$j.plist" 2>/dev/null || launchctl load "$LA/$PFX.$j.plist"
    echo "installed $PFX.$j"
  done
}

uninstall() {
  for j in "${JOBS[@]}"; do
    launchctl bootout "gui/$(id -u)/$PFX.$j" 2>/dev/null
    rm -f "$LA/$PFX.$j.plist"; echo "removed $PFX.$j"
  done
}

status() {
  launchctl list | awk -v p="$PFX.wiki-" 'NR==1 || index($0,p)'
  echo; "$HB" check || true
}

case "${1:---status}" in
  --install) install ;;
  --uninstall) uninstall ;;
  --status) status ;;
  *) sed -n 2,15p "$0"; exit 2 ;;
esac
