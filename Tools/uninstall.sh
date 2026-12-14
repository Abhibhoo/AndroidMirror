#!/usr/bin/env zsh
set -euo pipefail

pkill -x AndroidMirror 2>/dev/null || true
pkill -x AndroidMirrorApp 2>/dev/null || true
pkill -x scrcpy 2>/dev/null || true

ADB_BIN=$(command -v adb || echo "$HOME/Library/Android/sdk/platform-tools/adb")
if [[ -x "$ADB_BIN" ]]; then
  "$ADB_BIN" disconnect 2>/dev/null || true
  "$ADB_BIN" kill-server 2>/dev/null || true
fi
pkill -x adb 2>/dev/null || true

security delete-generic-password -s "com.abhibhoo.AndroidMirror.DevicePasscodes" 2>/dev/null || true
defaults delete com.abhibhoo.AndroidMirror 2>/dev/null || true
defaults delete com.abhibhooanandpersonalteam.AndroidMirrorApp 2>/dev/null || true

rm -rf \
  "$HOME/.android/adbkey" \
  "$HOME/.android/adbkey.pub" \
  "$HOME/Library/Caches/AndroidMirror" \
  "$HOME/Library/Caches/com.abhibhoo.AndroidMirror" \
  "$HOME/Library/Application Support/AndroidMirror" \
  "$HOME/Library/Application Support/com.abhibhoo.AndroidMirror" \
  "$HOME/Library/Saved Application State/com.abhibhoo.AndroidMirror.savedState" \
  "$HOME/Library/Group Containers/group.com.abhibhooanand.androidmirror" \
  "/Applications/Android Mirror.app" \
  "/Applications/AndroidMirrorApp.app"

echo "Android Mirror, its subprocesses, ADB pairing keys, and all local data have been removed."
