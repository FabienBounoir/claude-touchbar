#!/bin/bash
#
# claude-session-hook <EVENT>
#
# Called by Claude Code hooks with the event payload (JSON) on stdin. Keeps one
# state file per session in /tmp/claude-sessions, which the app watches.
#
# Runs on every tool call: a single jq, never blocks Claude, always exits 0.

DIR="${CLAUDE_TOUCHBAR_DIR:-/tmp/claude-sessions}"
umask 077                       # files hold command descriptions: owner only
INPUT="$(cat)"

# session_id is the first field of the payload; the character class also keeps
# it safe to use as a file name.
[[ "$INPUT" =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9_-]+)\" ]] || exit 0
SID="${BASH_REMATCH[1]}"
FILE="$DIR/$SID.json"

[ "$1" = "SessionEnd" ] && { rm -f "$FILE"; exit 0; }

mkdir -p "$DIR" 2>/dev/null
TMP="$DIR/.$SID.$$"

# $PPID is the claude process: `sh -c` execs a single command in place.
{ printf '%s\n' "$INPUT"; cat "$FILE" 2>/dev/null; } |
jq -s --arg event "$1" --arg sid "$SID" --argjson pid "$PPID" '
  .[0] as $in | (.[1] // {}) as $prev
  | ($in.tool_name // "") as $tool
  | ($in.tool_input // {}) as $args

  # null = this event says nothing about the state, leave the file alone.
  | (if   $event == "SessionStart"      then (if $in.source == "compact" then null else "starting" end)
     elif $event == "UserPromptSubmit"  then "thinking"
     elif $event == "PreCompact"        then "thinking"
     elif $event == "PreToolUse" or $event == "PermissionRequest" then
       (if   $tool == "AskUserQuestion"      then "waiting_input"
        elif $tool == "ExitPlanMode"         then "waiting_approval"
        elif $event == "PermissionRequest"   then "waiting_approval"
        else "tool_running" end)
     elif $event == "PostToolUse" or $event == "PostToolUseFailure" then "thinking"
     elif $event == "Stop"              then "done"
     elif $event == "StopFailure"       then "error"
     elif $event == "Interrupt"         then "idle"
     elif $event == "Notification"      then
       # idle_prompt is ignored on purpose: "done" already says it, and turning
       # every finished session into an alert makes the alerts meaningless.
       ($in.notification_type // "") as $n
       | if   ($prev.state // "" | startswith("waiting")) then null   # already known, with details
         elif $n == "permission_prompt" or ($n == "" and (($in.message // "") | test("permission"; "i")))
           then "waiting_approval"
         elif ["elicitation_dialog", "elicitation_url_dialog", "agent_needs_input", "quota_auto_resume_stale"] | index($n)
           then "waiting_input"
         else null end
     else null end) as $state

  | select($state != null)
  | {
      session_id: $sid, state: $state, pid: $pid,
      tool: (if $event == "PreCompact" then "Compact"
             elif $event == "Notification" then ($prev.tool // "")
             else $tool end),
      detail: ((if $event == "StopFailure" then $in.error
                else $args.description // ($args.file_path // empty | split("/") | last)
                     // $args.pattern // $args.query // $args.url // $args.skill
                     // $args.questions[0].question?
                     # "cd /some/where && make" -> "make"
                     // ($args.command // empty | sub("^cd [^;&\\n]+(&&|;|\\n)\\s*"; "")) end)
               // "" | tostring | split("\n")[0] // "" | .[0:120]),
      cwd: ($in.cwd // $prev.cwd // ""),
      transcript_path: ($in.transcript_path // $prev.transcript_path // ""),
      # A subagent reports its own model and window, not the session ones.
      model:        ((if $in.agent_id then null else $in.model end) // $prev.model // ""),
      context_size: ((if $in.agent_id then null else $in.context_window.context_window_size end) // $prev.context_size // 0),
      turn_started_at: (if $event == "UserPromptSubmit" then now else $prev.turn_started_at // 0 end),
      last_update: now
    }' > "$TMP" 2>/dev/null

if [ -s "$TMP" ]; then mv -f "$TMP" "$FILE"; else rm -f "$TMP"; fi
exit 0
