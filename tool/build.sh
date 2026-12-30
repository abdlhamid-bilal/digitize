#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
env=~/.local/opt/android-env.sh; [ ! -f "$env" ] || . "$env" # optional: PATH and ANDROID_HOME
python3 tool/server_command.py
args=()
[ -f config.json ] && args+=(--dart-define-from-file=config.json)
flutter build apk --release --target-platform android-arm64 --split-per-abi "${args[@]}"
