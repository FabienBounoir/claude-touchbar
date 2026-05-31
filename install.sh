#!/usr/bin/env bash
#
# Build + install Claude Touch Bar:
#   1. compile the Swift package (app + window helper)
#   2. install the helper and the hook script into ~/.local/bin
#   3. wire the Claude Code hooks into ~/.claude/settings.json
#   4. package and launch the menu-bar app
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
APP_DIR="$HOME/Applications/ClaudeTouchBar.app"
SETTINGS="$HOME/.claude/settings.json"
SESSION_DIR="/tmp/claude-sessions"

echo "📦 Installing Claude Touch Bar..."
mkdir -p "$BIN_DIR" "$SESSION_DIR"

# ── 1. Build ─────────────────────────────────────────────────────────────
echo "🔨 Building (swift build -c release)..."
( cd "$HERE" && swift build -c release )
BUILD_BIN="$(cd "$HERE" && swift build -c release --show-bin-path)"

# ── 2. Install the helper + hook script ──────────────────────────────────
echo "📥 Installing helper + hook into $BIN_DIR..."
install -m 755 "$BUILD_BIN/GetFrontmostWindow"     "$BIN_DIR/get-frontmost-window-info"
install -m 755 "$HERE/hooks/claude-session-hook.sh" "$BIN_DIR/claude-session-hook"

# ── 3. Wire up the Claude Code hooks ─────────────────────────────────────
echo "🪝 Configuring Claude Code hooks in $SETTINGS..."
mkdir -p "$(dirname "$SETTINGS")"
[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"
cp "$SETTINGS" "$SETTINGS.bak.$(date +%s)"   # always keep a backup

HOOK_CMD="$BIN_DIR/claude-session-hook"
TMP="$(mktemp)"
jq --arg cmd "$HOOK_CMD" '
  def ev($name): {hooks: [ {type: "command", command: ($cmd + " " + $name)} ]};
  .hooks //= {}
  | reduce ["SessionStart","UserPromptSubmit","PreToolUse","PostToolUse","Notification","Stop","SubagentStop","SessionEnd"][] as $name (
      .;
      .hooks[$name] = (
        ((.hooks[$name] // [])
          | map(select( any(.hooks[]?; (.command // "") | contains("claude-session-hook")) | not )))
        + [ ev($name) ]
      )
    )
' "$SETTINGS" > "$TMP" && mv "$TMP" "$SETTINGS"

# ── 4. Package the .app bundle ───────────────────────────────────────────
echo "📲 Packaging $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BUILD_BIN/ClaudeTouchBar" "$APP_DIR/Contents/MacOS/ClaudeTouchBar"
cp "$HERE/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"

# App icon — regenerate from the vector source if it isn't committed.
if [ ! -f "$HERE/Resources/AppIcon.icns" ]; then
  echo "🎨 Generating app icon..."
  swift "$HERE/tools/make-icon.swift" /tmp/ClaudeTouchBar.iconset >/dev/null
  iconutil -c icns /tmp/ClaudeTouchBar.iconset -o "$HERE/Resources/AppIcon.icns"
fi
cp "$HERE/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

# Ad-hoc sign so Accessibility permission sticks to a stable identity.
codesign --force --sign - "$APP_DIR" 2>/dev/null || \
  echo "⚠️  codesign failed; the app will still run but may re-prompt for Accessibility."

# ── 5. Launch ────────────────────────────────────────────────────────────
echo "🚀 Launching..."
open "$APP_DIR"

cat <<'EOF'

✅ Installed.

Next steps:
  • Grant Accessibility access when prompted
    (System Settings ▸ Privacy & Security ▸ Accessibility → enable ClaudeTouchBar).
  • Open a NEW Claude Code session — the hooks only attach to sessions started
    after install. Its button appears in the Touch Bar.

Quit any time from the 🤖 menu-bar item.
EOF
