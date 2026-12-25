#!/bin/bash
#
# Claude Code status line. The only place Claude Code gives the usage limits,
# so besides printing a line it stores them for the Touch Bar.

DIR="${CLAUDE_TOUCHBAR_DIR:-/tmp/claude-sessions}"
umask 077
INPUT="$(cat)"
mkdir -p "$DIR" 2>/dev/null
TMP="$DIR/.usage.$$"

# Every open session reports the figures of its own last response, so a quiet
# one may send old ones: keep the highest of the window. A lower figure is
# accepted once the higher one has gone 30 min unconfirmed (limits reset early).
{ printf '%s\n' "$INPUT"; cat "$DIR/usage.json" 2>/dev/null; } | jq -s '
  def pick($new; $old):
    if   $new.resets_at == null or $new.used_percentage == null then $old
    elif $old == null or $new.resets_at > $old.resets_at + 60
      or ($new.resets_at > $old.resets_at - 60 and $new.used_percentage >= $old.used_percentage)
      or now - $old.at > 1800
    then {used_percentage: $new.used_percentage, resets_at: $new.resets_at, at: now}
    else $old end;
  .[0].rate_limits as $new | (.[1] // {}) as $old
  | {five_hour: pick($new.five_hour; $old.five_hour), seven_day: pick($new.seven_day; $old.seven_day)}
' > "$TMP" 2>/dev/null
if [ -s "$TMP" ]; then mv -f "$TMP" "$DIR/usage.json"; else rm -f "$TMP"; fi

printf '%s' "$INPUT" | jq -r '
  def pct: "\(floor) %";
  [ .model.display_name,
    (.context_window.used_percentage // empty | "contexte " + pct),
    (.rate_limits.five_hour.used_percentage // empty | "5 h " + pct),
    (.rate_limits.seven_day.used_percentage // empty | "semaine " + pct)
  ] | map(select(. != null)) | join(" · ")' 2>/dev/null
exit 0
