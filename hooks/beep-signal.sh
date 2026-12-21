#!/usr/bin/env bash
# Claude Code hook: appends one line per event to signals.log, which BeepWatcher.ps1 reads and beeps on.
# Hooks run inside Claude Code itself, so this works whether the Claude window is in front, behind
# another app, or showing the Chat tab.
# Line format:  <unix time> <event> <session_id> <notification_type or tool_name or -> <cwd>
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
payload="$(cat)"
field() { printf '%s' "$payload" | grep -o "\"$1\" *: *\"[^\"]*\"" | head -n 1 | sed 's/.*: *"\(.*\)"/\1/'; }
event="$(field hook_event_name)"
session="$(field session_id)"
detail="$(field notification_type)"; [ -n "$detail" ] || detail="$(field tool_name)"; [ -n "$detail" ] || detail="-"
cwd="$(field cwd)"
printf '%s %s %s %s %s\n' "$(date +%s)" "${event:--}" "${session:--}" "$detail" "${cwd:--}" >> "$here/signals.log"
exit 0
