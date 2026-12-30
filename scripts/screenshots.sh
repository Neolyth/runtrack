#!/bin/bash
# Launches the freshly built apps in simulators with demo data and saves screenshots to ./shots.
# ONLY (optional) is a pattern of screenshot names to take, such as "replay". It skips the
# Watch unless it starts with "watch", such as "watch-done".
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
  [[ "$1" =~ ${ONLY:-.} ]] || return 0
  xcrun simctl launch --terminate-running-process "$IPHONE_UDID" com.neolyth.runtrack -demo YES -screen "$3" ${LANG_ARGS[@]+"${LANG_ARGS[@]}"} >/dev/null || return 1
  sleep "$2"
  echo "$(date +%T) $1"
  xcrun simctl io "$IPHONE_UDID" screenshot "shots/$1.png" >/dev/null 2>&1
  # A busy simulator can take a while to draw the first frame. An almost empty
  # image means it has not yet, so wait and take it again.
  for attempt in 1 2 3; do
    [ "$(stat -f%z "shots/$1.png" 2>/dev/null || echo 0)" -gt 120000 ] && break
    sleep 8
    xcrun simctl io "$IPHONE_UDID" screenshot "shots/$1.png" >/dev/null 2>&1
  done
}

# The run on the lock screen and in the Dynamic Island: first all cards inside the app, then the
# real thing, with a test that also taps Pause on the lock screen. It is slow, so on request only.
if [ "${ONLY:-}" = live ]; then
  shot 26-live 6 live
  LANG_ARGS=(-AppleLanguages "(de)" -AppleLocale de_DE)
  shot 26-live-de 6 live
  TEST_RUNNER_SHOTS_DIR="$PWD/shots" xcodebuild test \
    -project RunTrack.xcodeproj -scheme RunTrackLiveTests -only-testing:RunTrackLiveTests/LockScreenTests \
    -destination "id=$IPHONE_UDID" -derivedDataPath build \
    CODE_SIGN_IDENTITY=- > live-test.log 2>&1
  RESULT=$?
  # The Pause button needs this list of actions inside the app.
  ls "$APP/Metadata.appintents" && grep -c PauseRunIntent "$APP/Metadata.appintents/extract.actionsdata"
  grep -E "error:|Test Case|\*\* TEST" live-test.log | sort -u | head -n 40
  for f in shots/*.png; do sips -Z 1400 "$f" >/dev/null 2>&1 || true; done
  ls -la shots
  exit $RESULT
fi

# The home screen widget: all sizes inside the app, then the real one, added by a test.
if [ "${ONLY:-}" = widget ]; then
  shot 31-widget 6 widget
  xcrun simctl ui "$IPHONE_UDID" appearance dark || true
  shot 31-widget-dark 6 widget
  xcrun simctl ui "$IPHONE_UDID" appearance light || true
  LANG_ARGS=(-AppleLanguages "(de)" -AppleLocale de_DE)
  shot 31-widget-de 6 widget
  TEST_RUNNER_SHOTS_DIR="$PWD/shots" xcodebuild test \
    -project RunTrack.xcodeproj -scheme RunTrackLiveTests -only-testing:RunTrackLiveTests/HomeWidgetTests \
    -destination "id=$IPHONE_UDID" -derivedDataPath build \
    CODE_SIGN_IDENTITY=- > widget-test.log 2>&1
  RESULT=$?
  grep -E "error:|Test Case|\*\* TEST" widget-test.log | cut -c1-6000 | sort -u | head -n 40
  for f in shots/*.png; do sips -Z 1400 "$f" >/dev/null 2>&1 || true; done
  ls -la shots
  exit $RESULT
fi

shot 1-welcome 6 welcome
shot 2-home 8 home
shot 3-run 12 run
shot 4-history 8 history
shot 5-detail 12 detail
shot 25-intervals 8 intervals
shot 25-intervals-2 8 intervals-2
shot 26-replay 16 replay
# The 3D replay as a video too, because what matters is how it moves.
if [[ "replay-3d" =~ ${ONLY:-.} ]]; then
  set -m  # Without job control, background commands ignore the interrupt that ends a recording.
  xcrun simctl io "$IPHONE_UDID" recordVideo --codec h264 --force shots/replay-3d.mov >/dev/null 2>&1 &
  RECORDER=$!
  set +m
  shot 27-replay-3d 5 replay-3d
  sleep 75
  xcrun simctl io "$IPHONE_UDID" screenshot shots/28-replay-3d-end.png >/dev/null 2>&1
  kill -INT "$RECORDER"
  for _ in $(seq 120); do kill -0 "$RECORDER" 2>/dev/null || break; sleep 1; done
  kill -KILL "$RECORDER" 2>/dev/null || true
  # The recording is well over 100 MB, more than GitHub takes.
  for _ in 1 2 3; do  # On a busy Mac the video decoder is sometimes not available.
    avconvert --preset Preset960x540 --source shots/replay-3d.mov --output shots/replay-3d.mp4 --replace && break
    sleep 5
  done
  rm -f shots/replay-3d.mov
fi
shot 6-progress 8 progress
shot 6-progress-2 8 progress-2
shot 6-progress-3 8 progress-3
shot 6-progress-4 8 progress-4
shot 6-progress-5 8 progress-5
shot 6-progress-coach 8 progress-coach
shot 6-progress-coach-pace 8 progress-coach-pace
shot 7-settings 5 settings
shot 10-routes 6 routes
shot 14-route-start 8 route-start
shot 11-route-plan 10 route-plan
shot 12-route-detail 10 route-detail
shot 13-run-route 12 run-route
shot 14-plan 8 plan
shot 15-session 8 session
shot 16-coach 6 coach
shot 16-coach-memory 6 coach-memory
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
shot 19-progress-dark 8 progress
xcrun simctl ui "$IPHONE_UDID" appearance light || true
# A few screens in German.
LANG_ARGS=(-AppleLanguages "(de)" -AppleLocale de_DE)
shot de-1-welcome 6 welcome
shot de-2-home 8 home
shot de-3-run-route 12 run-route
shot de-4-detail 12 detail
shot de-11-routes 6 routes
shot de-12-route-plan 10 route-plan
shot de-5-plan 8 plan
shot de-6-session 8 session
shot de-7-coach 6 coach
shot de-7-coach-memory 6 coach-memory
shot de-8-goal 8 goal
shot de-9-friends 8 friends
shot de-10-intervals 8 intervals
shot de-10-intervals-2 8 intervals-2
shot de-11-replay 16 replay
shot de-13-progress 8 progress
shot de-13-progress-2 8 progress-2
shot de-13-progress-coach 8 progress-coach
LANG_ARGS=()
xcrun simctl shutdown "$IPHONE_UDID" || true

# The Watch app. Best effort: a failure here should not fail the build.
if [[ -z "${ONLY:-}" || "$ONLY" == watch* ]] && [ -d "$WATCH_APP" ] && [ -n "${WATCH_UDID:-}" ]; then
  xcrun simctl boot "$WATCH_UDID" || true
  xcrun simctl bootstatus "$WATCH_UDID" -b || true
  if xcrun simctl install "$WATCH_UDID" "$WATCH_APP"; then
    for screen in start done guided recover review live fuel summary nav map routes; do
      [[ "watch-$screen" =~ ${ONLY:-.} ]] || continue
      xcrun simctl launch --terminate-running-process "$WATCH_UDID" com.neolyth.runtrack.watchkitapp -demo YES -screen "$screen" >/dev/null || true
      sleep 6
      xcrun simctl io "$WATCH_UDID" screenshot "shots/watch-$screen.png" >/dev/null 2>&1 || true
    done
    for screen in start done guided recover review nav; do
      [[ "watch-$screen" =~ ${ONLY:-.} ]] || continue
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
ls shots/*.png >/dev/null
