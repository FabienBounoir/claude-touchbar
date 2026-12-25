#!/usr/bin/env bash
#
# Build + install (or update) Claude Touch Bar:
#   1. compile the Swift package
#   2. install the hook script into ~/.local/bin
#   3. wire the Claude Code hooks into ~/.claude/settings.json
#   4. package the menu-bar app, replace the running one, launch it
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
APP_DIR="$HOME/Applications/ClaudeTouchBar.app"
SETTINGS="$HOME/.claude/settings.json"
BUNDLE_ID="com.fabienbounoir.claudetouchbar"

command -v jq >/dev/null || { echo "❌ jq est requis : brew install jq"; exit 1; }

echo "🔨 Compilation…"
swift build -c release --package-path "$HERE"
BUILD_BIN="$(swift build -c release --package-path "$HERE" --show-bin-path)"

echo "🪝 Hooks Claude Code…"
mkdir -p "$BIN_DIR" "$(dirname "$SETTINGS")"
install -m 755 "$HERE/hooks/claude-session-hook.sh" "$BIN_DIR/claude-session-hook"
install -m 755 "$HERE/hooks/claude-statusline.sh" "$BIN_DIR/claude-touchbar-statusline"
rm -f "$BIN_DIR/get-frontmost-window-info"      # helper of version 1
[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"

# Drop our hooks from every event, then add the current list: rerunning is
# harmless and events we no longer use are cleaned up. Other hooks are kept.
# The status line feeds the usage gauges; one you already have is left alone.
NEW="$(jq --arg cmd "$BIN_DIR/claude-session-hook" --arg line "$BIN_DIR/claude-touchbar-statusline" '
  .hooks = ((.hooks // {})
    | map_values(map(.hooks |= map(select((.command // "") | contains("claude-session-hook") | not)))
                 | map(select(.hooks | length > 0)))
    | with_entries(select(.value | length > 0)))
  | reduce ("SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse",
            "PostToolUseFailure", "PreCompact", "Notification", "Stop", "StopFailure",
            "Interrupt", "SessionEnd") as $event (.;
      .hooks[$event] += [{hooks: [{type: "command", command: "\($cmd) \($event)", timeout: 5}]}])
  | .statusLine //= {type: "command", command: $line}
' "$SETTINGS")"
if [ "$NEW" != "$(jq . "$SETTINGS")" ]; then
  cp -p "$SETTINGS" "$SETTINGS.bak.$(date +%s)"
  printf '%s\n' "$NEW" > "$SETTINGS"
fi

jq -e '.statusLine.command | contains("claude-touchbar-statusline")' "$SETTINGS" >/dev/null ||
  echo "ℹ️  Tu as déjà une barre de statut : les jauges de limites ne s'afficheront pas."

echo "📲 Installation de l'app…"
# Without this, `open` would just bring back the old version still in memory.
pkill -x ClaudeTouchBar 2>/dev/null && sleep 1 || true
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BUILD_BIN/ClaudeTouchBar" "$APP_DIR/Contents/MacOS/"
cp "$HERE/Resources/Info.plist" "$APP_DIR/Contents/"
cp "$HERE/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/"
codesign --force --sign - "$APP_DIR"
# An ad-hoc signature changes with each build, and macOS ties the permissions
# to it: forget the stale ones so that it asks again.
for service in AppleEvents Accessibility PostEvent; do
  tccutil reset "$service" "$BUNDLE_ID" >/dev/null 2>&1 || true
done

open "$APP_DIR"

cat <<'EOF'

✅ Installé. Tes sessions Claude Code apparaissent dans la Touch Bar.

  • Au premier appui sur une pastille, autorise ClaudeTouchBar à contrôler
    Terminal : c'est ce qui permet d'ouvrir le bon onglet.
  • Barre fermée avec ✕ ? Menu 🤖 ▸ Afficher dans la Touch Bar.
EOF
