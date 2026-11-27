#!/bin/bash
# Builds the iPhone app (Release) and reinstalls it on the connected iPhone.
# Free signing expires after 7 days — run this to renew it.
# It builds the latest *published* version (its release tag, as the Mac and the other platforms get it), so the iPhone
# never runs work in progress. `--main` builds the current folder instead (for trying unreleased changes).
set -euo pipefail

export DEVELOPER_DIR="${DEVELOPER_DIR:-$(ls -d /Applications/Xcode*.app | sort -V | tail -1)/Contents/Developer}"
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BUILD_DIR="$HOME/Library/Caches/maskoret-iphone-build"
BUNDLE_ID=com.shlomodavid.maskoret

echo "▶ מחפש אייפון מחובר…"
JSON="$(mktemp)"
UDID=""
# Over Wi-Fi the tunnel comes up on demand, so the first listing may miss it.
for _ in 1 2 3 4 5; do
  xcrun devicectl list devices --json-output "$JSON" >/dev/null
  UDID="$(/usr/bin/python3 -c '
import json, sys
devs = json.load(open(sys.argv[1]))["result"]["devices"]
for d in devs:
    hw = d.get("hardwareProperties", {})
    conn = d.get("connectionProperties", {})
    # "disconnected" is a reachable iPhone whose tunnel opens on demand; "unavailable" is out of reach.
    if hw.get("platform") == "iOS" and hw.get("reality") == "physical" \
            and conn.get("tunnelState") in ("connected", "disconnected"):
        print(hw["udid"]); break
' "$JSON")"
  [ -n "$UDID" ] && break
  sleep 3
done
rm -f "$JSON"
if [ -z "$UDID" ]; then
  echo "✖ לא נמצא אייפון מחובר. חבר בכבל (או באותה רשת Wi‑Fi), בטל נעילה ונסה שוב."
  exit 1
fi
echo "  נמצא: $UDID"

SRC="$ROOT"
if [ "${1:-}" != "--main" ]; then
  echo "▶ בודק מה הגרסה האחרונה שפורסמה למק (ה-iPhone יוצא איתה; אנדרואיד נשאר בגרסה של Google Play)…"
  PUBLISHED=$(curl -fsS "https://shlomoappdev-netizen.github.io/maskoret-releases/latest.json?t=$(date +%s)" \
    | /usr/bin/python3 -c "import json,sys;d=json.load(sys.stdin);print(d.get('platforms',{}).get('mac',{}).get('version') or d['version'])") || PUBLISHED=""
  if [ -z "$PUBLISHED" ]; then
    echo "✖ לא הצלחתי לבדוק את הגרסה שפורסמה (אין אינטרנט?). נסה שוב."
    exit 1
  fi
  git fetch -q --tags origin
  if ! git rev-parse -q --verify "refs/tags/v$PUBLISHED" >/dev/null; then
    echo "✖ לא נמצא התג v$PUBLISHED. נסה שוב בעוד כמה דקות."
    exit 1
  fi
  # A separate copy of the published version, so the project folder (and work in it) isn't touched.
  SRC="$HOME/Library/Caches/maskoret-iphone-src"
  git worktree remove --force "$SRC" >/dev/null 2>&1 || rm -rf "$SRC"
  git worktree prune
  git worktree add -q --detach "$SRC" "v$PUBLISHED"
fi
cd "$SRC"

VERSION=$(/usr/bin/python3 -c "import json;print(json.load(open('version.json'))['version'])")
echo "▶ בונה את גרסה $VERSION (Release) — זה לוקח כמה דקות…"
LOG="$(mktemp)"
if ! xcodebuild -project Maskoret.xcodeproj -scheme MaskoretiOS \
  -configuration Release -destination "platform=iOS,id=$UDID" \
  -derivedDataPath "$BUILD_DIR" -allowProvisioningUpdates \
  -skipMacroValidation -skipPackagePluginValidation -quiet build >"$LOG" 2>&1; then
  grep -E "error:|BUILD FAILED" "$LOG" | head -5 || true
  if grep -qE "No Account for Team|No profiles for|valid credentials" "$LOG"; then
    TEAM=$(grep -m1 'DEVELOPMENT_TEAM = [A-Z0-9]' Maskoret.xcodeproj/project.pbxproj | sed 's/.*= \([A-Z0-9]*\);/\1/')
    echo
    echo "✖ Xcode לא מחובר לחשבון Apple שחותם על האפליקציה (צוות $TEAM)."
    echo "  פותח את Xcode. שם: Xcode ← Settings ← Accounts ← + ← Apple ID, והתחבר עם החשבון של הצוות הזה"
    echo "  (אם החשבון כבר ברשימה עם אזהרה — בחר בו והתחבר מחדש). אחר כך הרץ את הסקריפט שוב."
    open -a "$(dirname "$(dirname "$DEVELOPER_DIR")")" >/dev/null 2>&1 || true
  fi
  rm -f "$LOG"
  exit 1
fi
rm -f "$LOG"

APP="$(ls -d "$BUILD_DIR"/Build/Products/Release-iphoneos/*.app | head -1)"
echo "▶ מתקין על האייפון…"
xcrun devicectl device install app --device "$UDID" "$APP" >/dev/null

echo "▶ פותח את האפליקציה…"
xcrun devicectl device process launch --device "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 \
  || echo "  (לא נפתחה אוטומטית — אם האייפון נעול, פתח ידנית)"

echo "✔ מחשבון שכר $VERSION הותקנה מחדש. החתימה תקפה ל‑7 ימים."
