#!/usr/bin/env bash
#
# claude-session-hook.sh <EVENT>
#
# Invoked by Claude Code hooks. Reads the hook payload as JSON on stdin and
# maintains one session file per Claude Code session in /tmp/claude-sessions/.
# The Swift app watches that directory and renders the Touch Bar.
#
# This script MUST be fast and MUST never block Claude Code, so it always
# exits 0 and swallows all errors.

EVENT="$1"
SESSION_DIR="/tmp/claude-sessions"
HELPER="$HOME/.local/bin/get-frontmost-window-info"

mkdir -p "$SESSION_DIR" 2>/dev/null

# Claude Code spawns hooks detached from the controlling terminal, so we can't
# read our own tty. Resolve the session's tab tty with several strategies,
# most-precise first. Echoes "/dev/ttysNNN" on success.
#   args: $1 = starting pid (usually $$), uses globals TRANSCRIPT and CWD.
_norm_tty() {  # normalise a `ps tty` value; empty if none
  case "$1" in ""|"?"|"??") return 1 ;; /dev/*) printf '%s\n' "$1" ;; *) printf '/dev/%s\n' "$1" ;; esac
}

resolve_tty() {
  local start="$1" pid t lp cp ccwd cty

  # 1) Walk the parent chain (works when the hook isn't fully detached).
  pid="$start"
  while [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
    t="$(_norm_tty "$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')")" && { echo "$t"; return 0; }
    pid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')"
  done

  # 2) The claude process holding this session's transcript open -> its tty.
  if [ -n "$TRANSCRIPT" ] && [ -e "$TRANSCRIPT" ]; then
    lp="$(lsof -t -- "$TRANSCRIPT" 2>/dev/null | head -1)"
    if [ -n "$lp" ]; then
      t="$(_norm_tty "$(ps -o tty= -p "$lp" 2>/dev/null | tr -d ' ')")" && { echo "$t"; return 0; }
    fi
  fi

  # 3) Match `claude` processes whose cwd == this session's cwd.
  #    - exactly one match -> use it (also self-heals single-session dirs)
  #    - several          -> pick the one whose tty isn't already owned by
  #                          another session file (i.e. the newcomer's tab)
  if [ -n "$CWD" ]; then
    local -a cands=() ctys=()
    for cp in $(pgrep -x claude 2>/dev/null); do
      ccwd="$(lsof -a -p "$cp" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)"
      [ "$ccwd" = "$CWD" ] || continue
      cty="$(_norm_tty "$(ps -o tty= -p "$cp" 2>/dev/null | tr -d ' ')")" || continue
      cands+=("$cp"); ctys+=("$cty")
    done
    local count="${#cands[@]}"
    if [ "$count" -eq 1 ]; then
      echo "${ctys[0]}"; return 0
    elif [ "$count" -gt 1 ]; then
      local assigned
      assigned="$(jq -r --arg me "$SID" 'select(.session_id != $me) | .tty // empty' \
                    "$SESSION_DIR"/*.json 2>/dev/null)"
      local -a free=()
      local j=0
      while [ "$j" -lt "$count" ]; do
        printf '%s\n' "$assigned" | grep -qxF "${ctys[$j]}" || free+=("${ctys[$j]}")
        j=$((j + 1))
      done
      [ "${#free[@]}" -eq 1 ] && { echo "${free[0]}"; return 0; }
    fi
  fi

  return 1
}

# Read the whole stdin payload.
INPUT="$(cat 2>/dev/null)"

SID="$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null)"
# Without a session id we have nothing to key on.
[ -z "$SID" ] && exit 0

FILE="$SESSION_DIR/$SID.json"
CWD="$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null)"
TRANSCRIPT="$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)"
NOW="$(date +%s)"

# End of session: drop the file and we're done.
if [ "$EVENT" = "SessionEnd" ]; then
  rm -f "$FILE" 2>/dev/null
  exit 0
fi

# ── Derive the state + task from the event ───────────────────────────────
STATE="idle"
TASK=""
case "$EVENT" in
  SessionStart)
    STATE="starting"
    ;;
  UserPromptSubmit)
    STATE="thinking"
    ;;
  PreToolUse)
    STATE="tool_running"
    TASK="$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)"
    ;;
  PostToolUse)
    STATE="thinking"
    TASK="$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)"
    ;;
  Notification)
    MSG="$(printf '%s' "$INPUT" | jq -r '.message // empty' 2>/dev/null)"
    case "$MSG" in
      *error*|*Error*|*failed*|*Failed*)                STATE="error" ;;
      *permission*|*approve*|*Approve*|*allow*|*Allow*) STATE="waiting_approval" ;;
      *)                                                STATE="waiting_input" ;;
    esac
    TASK="$MSG"
    ;;
  Stop|SubagentStop)
    # Claude finished its turn — done, your move now.
    STATE="done"
    ;;
  *)
    STATE="idle"
    ;;
esac

# ── Carry over terminal/window info from the existing file ───────────────
T_APP=""
T_PID="0"
W_ID="0"
STARTED=""
TTY=""
TERM_PROG=""
TERM_SESS=""
if [ -f "$FILE" ]; then
  T_APP="$(jq -r '.terminal_app // ""'   "$FILE" 2>/dev/null)"
  T_PID="$(jq -r '.terminal_pid // 0'    "$FILE" 2>/dev/null)"
  W_ID="$(jq -r  '.window_id // 0'       "$FILE" 2>/dev/null)"
  STARTED="$(jq -r '.started_at // empty' "$FILE" 2>/dev/null)"
  TTY="$(jq -r '.tty // ""'              "$FILE" 2>/dev/null)"
  TERM_PROG="$(jq -r '.term_program // ""' "$FILE" 2>/dev/null)"
  TERM_SESS="$(jq -r '.term_session // ""' "$FILE" 2>/dev/null)"
fi
[ -z "$STARTED" ] && STARTED="$NOW"

# ── Capture tab identity (tty + terminal program) once ───────────────────
# The hook shares the session's controlling terminal, so $$'s tty *is* the
# tab/pane's tty — the universal key to re-select the exact tab later.
if [ "$EVENT" = "SessionStart" ] || [ -z "$TTY" ]; then
  _TTY="$(resolve_tty "$$")"
  [ -n "$_TTY" ] && TTY="$_TTY"
  [ -n "${TERM_PROGRAM:-}" ] && TERM_PROG="$TERM_PROGRAM"
  _TS="${ITERM_SESSION_ID:-${TERM_SESSION_ID:-}}"
  [ -n "$_TS" ] && TERM_SESS="$_TS"
fi

# ── Capture the frontmost terminal window ────────────────────────────────
# At SessionStart the frontmost window is the terminal that launched Claude.
# Also re-capture if we somehow never got it (e.g. hook installed mid-session).
if { [ "$EVENT" = "SessionStart" ] || [ -z "$T_PID" ] || [ "$T_PID" = "0" ]; } \
   && [ -x "$HELPER" ]; then
  WIN="$("$HELPER" 2>/dev/null)"
  if [ -n "$WIN" ]; then
    _APP="$(printf '%s' "$WIN" | jq -r '.app // ""'      2>/dev/null)"
    _PID="$(printf '%s' "$WIN" | jq -r '.pid // 0'       2>/dev/null)"
    _WID="$(printf '%s' "$WIN" | jq -r '.windowID // 0'  2>/dev/null)"
    [ -n "$_APP" ] && T_APP="$_APP"
    [ -n "$_PID" ] && T_PID="$_PID"
    [ -n "$_WID" ] && W_ID="$_WID"
  fi
fi

# Sanitise numerics for --argjson.
T_PID="${T_PID//[!0-9]/}"; [ -z "$T_PID" ] && T_PID="0"
W_ID="${W_ID//[!0-9]/}";   [ -z "$W_ID" ]  && W_ID="0"
STARTED="${STARTED//[!0-9]/}"; [ -z "$STARTED" ] && STARTED="$NOW"

# ── Write the session file atomically ────────────────────────────────────
TMP="$(mktemp "$SESSION_DIR/.tmp.XXXXXX" 2>/dev/null)"
[ -z "$TMP" ] && exit 0
jq -n \
  --arg     sid      "$SID" \
  --arg     state    "$STATE" \
  --arg     task     "$TASK" \
  --arg     tapp     "$T_APP" \
  --argjson tpid     "$T_PID" \
  --argjson wid      "$W_ID" \
  --arg     tty      "$TTY" \
  --arg     termprog "$TERM_PROG" \
  --arg     termsess "$TERM_SESS" \
  --argjson started  "$STARTED" \
  --argjson now      "$NOW" \
  --arg     cwd      "$CWD" \
  '{
     session_id:   $sid,
     state:        $state,
     task:         $task,
     terminal_app: $tapp,
     terminal_pid: $tpid,
     window_id:    $wid,
     tty:          $tty,
     term_program: $termprog,
     term_session: $termsess,
     started_at:   $started,
     last_update:  $now,
     cwd:          $cwd
   }' > "$TMP" 2>/dev/null && mv -f "$TMP" "$FILE" 2>/dev/null

rm -f "$TMP" 2>/dev/null
exit 0
