#!/usr/bin/env bash
# Use a new device for each run. These tests replace the app's local library.
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-}" in
  ios)
    derived=$(mktemp -d)
    device=$(xcrun simctl create "Scoretrackrr-UI-$$" com.apple.CoreSimulator.SimDeviceType.iPhone-17e)
    trap 'xcrun simctl delete "$device"; rm -rf "$derived"' EXIT
    xcodebuild test -project ios/App/App.xcodeproj -scheme App \
      -configuration Debug -jobs 3 -destination "id=$device" -parallel-testing-enabled NO \
      -derivedDataPath "$derived" \
      -only-testing:AppUITests/ScoretrackrrUITests/testScoreUndoAndResumeAfterRelaunch
    ;;
  android)
    sdk=${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK}
    export PATH="$sdk/platform-tools:$sdk/emulator:$sdk/cmdline-tools/latest/bin:$PATH"
    case "$(uname -m)" in
      arm64|aarch64) abi=arm64-v8a ;;
      *) abi=x86_64 ;;
    esac
    image="system-images;android-36;google_apis;$abi"
    port=${UI_EMULATOR_PORT:-5580}
    serial="emulator-$port"
    if adb devices | grep -q "^$serial[[:space:]]"; then
      echo "Emulator port $port already in use" >&2
      exit 1
    fi
    export ANDROID_AVD_HOME
    ANDROID_AVD_HOME=$(mktemp -d)
    name="scoretrackrr-ui-$$"
    cleanup() {
      if [[ -n ${pid:-} ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" || true
      fi
      rm -rf "$ANDROID_AVD_HOME"
    }
    trap cleanup EXIT
    echo no | avdmanager create avd --name "$name" --package "$image" --device pixel_6
    emulator -avd "$name" -port "$port" -no-window -no-snapshot -no-boot-anim -no-audio -gpu software &
    pid=$!
    for ((attempt=0; attempt<150; attempt++)); do
      kill -0 "$pid"
      if [[ $(adb -s "$serial" shell getprop sys.boot_completed 2>/dev/null) == 1 ]]; then break; fi
      sleep 2
    done
    [[ $(adb -s "$serial" emu avd name | head -n 1 | tr -d '\r') == "$name" ]]
    [[ $(adb -s "$serial" shell getprop sys.boot_completed) == 1 ]]
    adb -s "$serial" shell input keyevent KEYCODE_WAKEUP
    adb -s "$serial" shell wm dismiss-keyguard
    cd android
    ANDROID_SERIAL="$serial" ./gradlew --max-workers=3 :app:connectedDebugAndroidTest \
      '-Pandroid.testInstrumentationRunnerArguments.class=app.scoretrackrr.mobile.AppFlowTest#playersScoreUndoAndResume'
    ;;
  *) echo "Usage: $0 ios|android" >&2; exit 2 ;;
esac
