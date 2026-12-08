#!/bin/bash
# Désinstalle Claude Quota.
LABEL="com.chk.claude-quota"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -x ClaudeQuota 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/Claude Quota.app" "$HOME/.claude-quota"
echo "🗑  Claude Quota désinstallé."
