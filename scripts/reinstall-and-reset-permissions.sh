#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_ID="local.intentcapture.mac"
INSTALLED_APP="/Applications/iCap.app"
LEGACY_APP="/Applications/IntentCapture.app"

pkill -x iCap >/dev/null 2>&1 || true
pkill -x IntentCapture >/dev/null 2>&1 || true

bash "$ROOT/scripts/package-macos.sh"

rm -rf "$INSTALLED_APP" "$LEGACY_APP"
ditto "$ROOT/build/iCap.app" "$INSTALLED_APP"

tccutil reset ScreenCapture "$APP_ID" >/dev/null 2>&1 || true
tccutil reset Accessibility "$APP_ID" >/dev/null 2>&1 || true

echo "Installed $INSTALLED_APP"
echo "Reset Screen Recording and Accessibility permissions for $APP_ID"
echo "Open iCap, grant Screen Recording permission, then quit and reopen it once."
