#!/bin/bash
# Launches the freshly built apps in simulators with demo data and saves screenshots to ./shots.
# Expects IPHONE_UDID and WATCH_UDID in the environment and the build in ./build.
set -uo pipefail
mkdir -p shots
APP=build/Build/Products/Debug-iphonesimulator/RunTrack.app
WATCH_APP=build/Build/Products/Debug-watchsimulator/RunTrackWatch.app

xcrun simctl boot "$IPHONE_UDID" || true
xcrun simctl bootstatus "$IPHONE_UDID" -b
xcrun simctl status_bar "$IPHONE_UDID" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl install "$IPHONE_UDID" "$APP" || exit 1

LANG_ARGS=()  # set to (-AppleLanguages "(de)" -AppleLocale de_DE) for German screens
shot() { # name, seconds to settle, screen
  xcrun simctl launch --terminate-running-process "$IPHONE_UDID" com.neolyth.runtrack -demo YES -screen "$3" ${LANG_ARGS[@]+"${LANG_ARGS[@]}"} >/dev/null || return 1
  sleep "$2"
  xcrun simctl io "$IPHONE_UDID" screenshot "shots/$1.png" >/dev/null 2>&1
  # A busy simulator can take a while to draw the first frame. An almost empty
  # image means it has not yet, so wait and take it again.
  for attempt in 1 2 3; do
    [ "$(stat -f%z "shots/$1.png" 2>/dev/null || echo 0)" -gt 120000 ] && break
    sleep 8
    xcrun simctl io "$IPHONE_UDID" screenshot "shots/$1.png" >/dev/null 2>&1
  done
}

# The run on the lock screen and in the Dynamic Island: all cards inside the app, then the real
# thing on the home screen and, where the Simulator lets us lock it, on the lock screen.
live() { # name suffix
  shot "26-live$1" 6 live
  xcrun simctl launch "$IPHONE_UDID" com.apple.Preferences >/dev/null
  sleep 4
  xcrun simctl io "$IPHONE_UDID" screenshot "shots/27-live-island$1.png" >/dev/null 2>&1
  open -a Simulator --args -CurrentDeviceUDID "$IPHONE_UDID"
  sleep 8
  osascript -e 'tell application "Simulator" to activate' -e 'delay 1' \
    -e 'tell application "System Events" to keystroke "l" using command down' || echo "Could not lock the simulator"
  sleep 3
  xcrun simctl io "$IPHONE_UDID" screenshot "shots/28-live-lock$1.png" >/dev/null 2>&1
  # Launching an app unlocks it again.
}
live ""
LANG_ARGS=(-AppleLanguages "(de)" -AppleLocale de_DE)
live -de
LANG_ARGS=()
if [ "${SHOTS_ONLY:-}" = live ]; then
  for f in shots/*.png; do sips -Z 1400 "$f" >/dev/null 2>&1 || true; done
  ls -la shots
  exit 0
fi

shot 1-welcome 6 welcome
shot 2-home 8 home
shot 3-run 12 run
shot 4-history 8 history
shot 5-detail 12 detail
shot 25-intervals 8 intervals
shot 6-progress 5 progress
shot 7-settings 5 settings
shot 10-routes 6 routes
shot 14-route-start 8 route-start
shot 11-route-plan 10 route-plan
shot 12-route-detail 10 route-detail
shot 13-run-route 12 run-route
shot 14-plan 8 plan
shot 15-session 8 session
shot 16-coach 6 coach
shot 17-goal 8 goal
shot 18-plan-intro 5 plan-empty
shot 20-friends 8 friends
shot 21-friend 8 friend
shot 22-friends-invite 6 friends-invite
shot 23-friends-intro 5 friends-intro
shot 24-month 4 month
xcrun simctl ui "$IPHONE_UDID" appearance dark || true
shot 8-home-dark 5 home
shot 9-detail-dark 10 detail
shot 19-plan-dark 8 plan
xcrun simctl ui "$IPHONE_UDID" appearance light || true
# A few screens in German.
LANG_ARGS=(-AppleLanguages "(de)" -AppleLocale de_DE)
shot de-1-welcome 6 welcome
shot de-2-home 8 home
shot de-3-run-route 12 run-route
shot de-4-detail 12 detail
shot de-5-plan 8 plan
shot de-6-session 8 session
shot de-7-coach 6 coach
shot de-8-goal 8 goal
shot de-9-friends 8 friends
shot de-10-intervals 8 intervals
LANG_ARGS=()
xcrun simctl shutdown "$IPHONE_UDID" || true

# The Watch app. Best effort: a failure here should not fail the build.
if [ -d "$WATCH_APP" ] && [ -n "${WATCH_UDID:-}" ]; then
  xcrun simctl boot "$WATCH_UDID" || true
  xcrun simctl bootstatus "$WATCH_UDID" -b || true
  if xcrun simctl install "$WATCH_UDID" "$WATCH_APP"; then
    for screen in start guided recover review live fuel summary nav map routes; do
      xcrun simctl launch --terminate-running-process "$WATCH_UDID" com.neolyth.runtrack.watchkitapp -demo YES -screen "$screen" >/dev/null || true
      sleep 6
      xcrun simctl io "$WATCH_UDID" screenshot "shots/watch-$screen.png" >/dev/null 2>&1 || true
    done
    for screen in start guided recover review nav; do
      xcrun simctl launch --terminate-running-process "$WATCH_UDID" com.neolyth.runtrack.watchkitapp -demo YES -screen "$screen" -AppleLanguages "(de)" -AppleLocale de_DE >/dev/null || true
      sleep 6
      xcrun simctl io "$WATCH_UDID" screenshot "shots/watch-de-$screen.png" >/dev/null 2>&1 || true
    done
  fi
  xcrun simctl shutdown "$WATCH_UDID" || true
else
  echo "Watch app or simulator not found: $(ls build/Build/Products 2>/dev/null)"
fi

# Crash reports, if any, trimmed to the part that names the cause.
for report in ~/Library/Logs/DiagnosticReports/RunTrack*.ips; do
  [ -f "$report" ] || continue
  python3 scripts/crash_summary.py "$report" > "shots/crash-$(basename "$report" .ips).txt" 2>&1 || head -c 6000 "$report" > "shots/crash-$(basename "$report" .ips).txt"
done

# Keep the iPhone files small enough to review quickly.
for f in shots/[0-9]*.png shots/de-*.png; do sips -Z 1400 "$f" >/dev/null 2>&1 || true; done
ls -la shots
[ -f shots/2-home.png ]
