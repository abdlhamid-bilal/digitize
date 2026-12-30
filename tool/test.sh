#!/usr/bin/env bash
# Tests on an emulator or phone (on a PC, OpenCV would need a compiler).
set -euo pipefail
cd "$(dirname "$0")/.."
env=~/.local/opt/android-env.sh; [ ! -f "$env" ] || . "$env" # optional: PATH and ANDROID_HOME
adb push test/images/. /data/local/tmp/digitize/ >/dev/null
python3 tool/server_command.py
args=()
[ -f test-ai.json ] && args+=(--dart-define-from-file=test-ai.json) # AI_URL and AI_CODE, otherwise the tests with real AI are skipped
flutter test integration_test/all_test.dart -d "${ANDROID_SERIAL:-$(adb devices | awk '/\tdevice/{print $1; exit}')}" "${args[@]}"
