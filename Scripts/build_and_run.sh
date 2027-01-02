#!/bin/bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$repo_root"
out="${OVIA_OUTPUT_DIR:-$repo_root/.build-output}"
mode=${1:-run}
config=Debug
action=build
case "$mode" in
  release) config=Release;;
  stress) config=Release; action=test;;
  test) action=test;;
  analyze) action=analyze;;
esac
derived="$out/Xcode/Tests"
if [[ "$mode" == release ]]; then derived="$out/Xcode/Release"; fi
set --
if [[ "$mode" == release ]]; then
  set -- DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=all \
    "OTHER_SWIFT_FLAGS=\$(inherited) -file-prefix-map $repo_root=. -file-prefix-map $HOME=." \
    "OTHER_CFLAGS=\$(inherited) -ffile-prefix-map=$repo_root=. -ffile-prefix-map=$HOME=."
elif [[ "$mode" == stress ]]; then
  set -- ENABLE_TESTABILITY=YES ENABLE_HARDENED_RUNTIME=NO
fi
xcodebuild -project OVIA.xcodeproj -scheme OVIA -configuration "$config" -derivedDataPath "$derived" -destination 'platform=macOS,arch=arm64' "$action" "$@"
app="$derived/Build/Products/$config/OVIA.app"
case "$mode" in
  run|--verify)
    open "$app" --env OVIA_DATA="$out/Development"
    if [[ "$mode" == --verify ]]; then sleep 2; pgrep -f "^$app/Contents/MacOS/OVIA"; fi;;
esac
