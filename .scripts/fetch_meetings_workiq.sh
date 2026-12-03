#!/bin/bash
# Fetch meetings from Outlook via WorkIQ MCP (through GitHub Copilot CLI)
# Outputs in Markdown format for integration with daily worknotes
#
# Usage:
#     ./fetch_meetings_workiq.sh [YYYY-MM-DD]
#
# Requires: copilot CLI with WorkIQ MCP server configured, jq

set -euo pipefail

# Ensure binaries are in PATH (needed when invoked from Neovim jobstart)
export PATH="/opt/homebrew/bin:$HOME/.local/bin:$PATH"

# Talk to the Copilot API directly (no local proxy). Clear any inherited
# provider override so a stale proxy setting can't hijack the request.
unset COPILOT_PROVIDER_TYPE COPILOT_PROVIDER_BASE_URL

# Debug log — written on every run; tail /tmp/meetings_debug.log to diagnose
DEBUGLOG="/tmp/meetings_debug.log"
echo "=== $(date) ===" > "$DEBUGLOG"
echo "PATH=$PATH" >> "$DEBUGLOG"
echo "COPILOT=$(which copilot 2>&1)" >> "$DEBUGLOG"

TARGET_DATE="${1:-$(date +%Y-%m-%d)}"
echo "TARGET_DATE=$TARGET_DATE" >> "$DEBUGLOG"

# Build the prompt — ask for raw ISO-8601 timestamps (with offset) so the
# shell can do the JST conversion deterministically.  Asking the model to
# convert timezones is unreliable; it tends to relabel UTC as JST.
#
# JST window for the TARGET_DATE = [TARGET_DATE 00:00 +09:00, +1day 00:00 +09:00)
# Equivalent UTC window: [TARGET_DATE-1 15:00Z, TARGET_DATE 15:00Z)
JST_DAY_START_UTC=$(TZ=UTC date -j -f "%Y-%m-%d %H:%M:%S %z" "${TARGET_DATE} 00:00:00 +0900" "+%Y-%m-%dT%H:%M:%SZ" 2>/dev/null)
JST_DAY_END_UTC=$(TZ=UTC date -j -v+1d -f "%Y-%m-%d %H:%M:%S %z" "${TARGET_DATE} 00:00:00 +0900" "+%Y-%m-%dT%H:%M:%SZ" 2>/dev/null)
echo "JST_WINDOW_UTC=[$JST_DAY_START_UTC, $JST_DAY_END_UTC)" >> "$DEBUGLOG"

PROMPT="Use the workiq tool to fetch my Outlook calendar meetings whose start time falls between ${JST_DAY_START_UTC} and ${JST_DAY_END_UTC} (this is the JST calendar day ${TARGET_DATE}).

CRITICAL OUTPUT INSTRUCTIONS — follow exactly:
1. Your ENTIRE response must be a single valid JSON array. Nothing else.
2. NO markdown, NO code fences, NO commentary, NO explanation, NO planning summary.
3. Each element must have EXACTLY these fields:
   - \"subject\": meeting title (string)
   - \"start\": start time as a full ISO-8601 timestamp WITH timezone offset, exactly as WorkIQ returned it (e.g. \"2026-04-21T00:00:00Z\" or \"2026-04-21T09:00:00+09:00\"). Do NOT convert, do NOT strip the offset, do NOT change the value.
   - \"end\": end time as a full ISO-8601 timestamp WITH timezone offset (same rules as start).
   - \"attendees\": array of attendee display names (array of strings; may be empty)
   - \"teamsLink\": Teams meeting URL or null
4. Pass through WorkIQ's timestamps verbatim. The shell will handle timezone conversion. If WorkIQ returns a naive timestamp without an offset, append \"Z\" to mark it as UTC.
5. Do NOT ask for clarification. Do NOT skip meetings due to timezone uncertainty.
6. If there are no meetings, output exactly: []

Example of correct output (your reply must look EXACTLY like this — just with real data):
[{\"subject\":\"Standup\",\"start\":\"2026-04-21T01:00:00Z\",\"end\":\"2026-04-21T01:30:00Z\",\"attendees\":[\"Alice\",\"Bob\"],\"teamsLink\":null}]"

# Run copilot in non-interactive mode with silent output (only the agent's
# final response, no event stream).  Speedup flags:
#   --disable-builtin-mcps      skip github-mcp-server load
#   --disable-mcp-server …      skip unrelated user MCPs (context7, githubs, Atlassian)
#   --no-ask-user               never block on agent questions
#   --deny-tool workiq(call_function)  raw Graph calls 400 "Access denied";
#                               forces the model onto workiq `ask`
#   haiku-4.5 instead of opus   faster, plenty capable for JSON formatting
TMPFILE=$(mktemp /tmp/copilot_meetings.XXXXXX)
trap 'rm -f "$TMPFILE"' EXIT

set +e
timeout 600 copilot \
    --model claude-haiku-4.5 \
    -p "$PROMPT" \
    --allow-tool=workiq \
    --deny-tool='workiq(call_function)' \
    --disable-builtin-mcps \
    --disable-mcp-server context7 \
    --disable-mcp-server github-personal \
    --disable-mcp-server github-microsoft \
    --disable-mcp-server Atlassian \
    --no-ask-user \
    --no-color \
    -s \
    > "$TMPFILE" 2>>"$DEBUGLOG"
COPILOT_EXIT=$?
set -e
echo "COPILOT_EXIT=$COPILOT_EXIT" >> "$DEBUGLOG"

RAW_OUTPUT=$(cat "$TMPFILE")
echo "RAW_OUTPUT bytes: $(echo -n "$RAW_OUTPUT" | wc -c)" >> "$DEBUGLOG"
echo "RAW_OUTPUT content:" >> "$DEBUGLOG"
echo "$RAW_OUTPUT" >> "$DEBUGLOG"

if [ -z "$RAW_OUTPUT" ]; then
    echo "FAIL: copilot returned no output (exit $COPILOT_EXIT)" >> "$DEBUGLOG"
    if [ "$COPILOT_EXIT" -ne 0 ]; then
        echo "   Error: copilot exited $COPILOT_EXIT (see /tmp/meetings_debug.log)"
    else
        echo "   No meetings scheduled"
    fi
    exit 0
fi

# ---- Extract JSON array from the response ----
# The LLM may wrap the array in markdown fences, prepend explanation, etc.
# Try several extraction strategies, strictest first.

JSON_ARRAY=""

# Method 1: Strip leading/trailing fences and check if the whole thing parses as an array
CLEANED=$(printf '%s' "$RAW_OUTPUT" | sed -E 's/^[[:space:]]*```(json)?[[:space:]]*//; s/[[:space:]]*```[[:space:]]*$//')
if echo "$CLEANED" | jq -e 'type == "array"' >/dev/null 2>&1; then
    JSON_ARRAY="$CLEANED"
    echo "Method 1 (fence-stripped) matched: $(echo -n "$JSON_ARRAY" | wc -c) bytes" >> "$DEBUGLOG"
fi

# Method 2: Find an array containing objects: '[' ... '{' ... '}' ... ']'
if [ -z "$JSON_ARRAY" ]; then
    CANDIDATE=$(echo "$RAW_OUTPUT" | perl -0777 -ne 'if (/(\[\s*\{.*\}\s*\])/s) { print $1 }')
    if echo "$CANDIDATE" | jq -e 'type == "array"' >/dev/null 2>&1; then
        JSON_ARRAY="$CANDIDATE"
        echo "Method 2 (array-of-objects) matched: $(echo -n "$JSON_ARRAY" | wc -c) bytes" >> "$DEBUGLOG"
    fi
fi

# Method 3: Empty-array literal anywhere in the output
if [ -z "$JSON_ARRAY" ]; then
    if echo "$RAW_OUTPUT" | grep -qE '(^|[^[:alnum:]])\[\s*\]([^[:alnum:]]|$)'; then
        JSON_ARRAY="[]"
        echo "Method 3 (empty-array literal) matched" >> "$DEBUGLOG"
    fi
fi

# Method 4: Repair truncated arrays (copilot killed by timeout mid-response).
# If RAW_OUTPUT starts with '[' and contains complete objects but no closing ']',
# walk back to the last balanced '}' and close the array there.
if [ -z "$JSON_ARRAY" ]; then
    REPAIRED=$(printf '%s' "$CLEANED" | python3 -c '
import sys
s = sys.stdin.read().strip()
if not s.startswith("["):
    sys.exit(0)
# Scan for the last position where the array is balanced and a top-level object
# just closed. Track string-escape state to ignore braces inside strings.
depth = 0
in_str = False
esc = False
last_good = -1
for i, ch in enumerate(s):
    if esc:
        esc = False
        continue
    if ch == "\\" and in_str:
        esc = True
        continue
    if ch == "\"":
        in_str = not in_str
        continue
    if in_str:
        continue
    if ch == "{":
        depth += 1
    elif ch == "}":
        depth -= 1
        if depth == 0:
            last_good = i  # position of a closed top-level object
if last_good >= 0:
    sys.stdout.write(s[:last_good + 1] + "]")
')
    if [ -n "$REPAIRED" ] && echo "$REPAIRED" | jq -e 'type == "array"' >/dev/null 2>&1; then
        JSON_ARRAY="$REPAIRED"
        echo "Method 4 (truncation-repair) matched: $(echo -n "$JSON_ARRAY" | wc -c) bytes, $(echo "$JSON_ARRAY" | jq length) meeting(s) recovered" >> "$DEBUGLOG"
    fi
fi

if [ -z "$JSON_ARRAY" ]; then
    echo "FAIL: no valid JSON array could be extracted" >> "$DEBUGLOG"
    echo "   No meetings scheduled"
    exit 0
fi

MEETING_COUNT=$(echo "$JSON_ARRAY" | jq 'length' 2>/dev/null || echo 0)
echo "MEETING_COUNT=$MEETING_COUNT" >> "$DEBUGLOG"
if [ "$MEETING_COUNT" = "0" ]; then
    echo "   No meetings scheduled"
    exit 0
fi

# ---- Format as markdown ----
# Convert ISO-8601 timestamps to JST HH:MM via python (handles +00:00, +0900, Z).
echo "$JSON_ARRAY" | python3 -c '
import json, sys

meetings = json.load(sys.stdin)
meetings.sort(key=lambda m: m.get("start") or "9999")
for m in meetings:
    subj = m.get("subject") or "(untitled)"
    attendees = m.get("attendees") or []
    att = ", ".join(attendees) if attendees else "N/A"
    link = m.get("teamsLink") or "N/A"
    print(f"### {subj}")
    print(f"- **Attendees:** {att}")
    print(f"- **Teams Link:** {link}")
    print(f"- **Agenda:**")
    print(f"- **Notes:**")
    print()
'
