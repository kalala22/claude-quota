#!/bin/bash
# Installe Claude Quota : une app dans la barre des menus qui affiche ton usage Claude.
# Usage : ./install.sh
set -e

LABEL="com.chk.claude-quota"
APP="$HOME/Applications/Claude Quota.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
ICI="$(cd "$(dirname "$0")" && pwd)"

if ! command -v swiftc >/dev/null; then
  echo "❌ Le compilateur Swift est introuvable. Installe les outils : xcode-select --install"
  exit 1
fi

echo "🔨 Compilation…"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -x ClaudeQuota 2>/dev/null || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$HOME/Library/LaunchAgents"
swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos13" \
  "$ICI/ClaudeQuota.swift" -o "$APP/Contents/MacOS/ClaudeQuota"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Claude Quota</string>
  <key>CFBundleIdentifier</key><string>$LABEL.app</string>
  <key>CFBundleExecutable</key><string>ClaudeQuota</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
codesign --force -s - "$APP" >/dev/null 2>&1 || true

# Lancement automatique à l'ouverture de session
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$APP/Contents/MacOS/ClaudeQuota</string></array>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
EOF
launchctl bootstrap "gui/$(id -u)" "$PLIST"

# Ancienne version (notification seule) : plus nécessaire
rm -rf "$HOME/.claude-quota"

echo "✅ Claude Quota est installé : regarde en haut à droite de l'écran, dans la barre des menus."
echo "   Il se lancera tout seul à chaque ouverture de session."
