#!/bin/sh
# Renders the app's screens with synthetic data on a simulator and collects the pictures. Build the
# tests first (`xcodebuild test` or `build-for-testing` with `-derivedDataPath build/DerivedData`).
# Used by .github/workflows/ios.yml; see ios/README.md.
#
#   scripts/render-screens.sh <udid> <name> <en|vi> <light|dark> <content size> <test class>...
set -eu
udid=$1 name=$2 language=$3 appearance=$4 text_size=$5
shift 5
cd "$(dirname "$0")/.."
region=US
[ "$language" = vi ] && region=VN

shots="$PWD/build/screens/$name"
log="$PWD/build/screens-$name.log"
rm -rf "$shots"
mkdir -p "$shots"

xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl ui "$udid" appearance "$appearance"
xcrun simctl ui "$udid" content_size "$text_size"
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 \
  --wifiBars 3 --cellularBars 4 || true
# The keyboard's own introduction would cover the screen under it.
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true

# The test asks for a picture with NAME.want and goes on when NAME.png is there.
(
  while :; do
    for request in "$shots"/*.want; do
      [ -e "$request" ] || continue
      picture=${request%.want}
      if xcrun simctl io "$udid" screenshot --type=png "$picture.part" >/dev/null 2>&1; then
        # The test may have given up waiting and gone on to another screen.
        if [ -e "$request" ]; then mv "$picture.part" "$picture.png"; else rm -f "$picture.part"; fi
      fi
      rm -f "$request"
    done
    sleep 0.1
  done
) &
camera=$!
trap 'kill "$camera" 2>/dev/null || true
xcrun simctl ui "$udid" content_size large || true
xcrun simctl ui "$udid" appearance light || true' EXIT

only=""
for class in "$@"; do only="$only -only-testing:DeweeTests/$class"; done
status=0
# shellcheck disable=SC2086 # `only` is a list of arguments without spaces.
TEST_RUNNER_DEWEE_RENDER_DIR="$shots" xcodebuild test-without-building \
  -project Dewee.xcodeproj -scheme Dewee -destination "id=$udid" -derivedDataPath build/DerivedData \
  -parallel-testing-enabled NO -collect-test-diagnostics never -testLanguage "$language" -testRegion "$region" $only \
  >"$log" 2>&1 || status=$?
grep -E "error:|Test Case .* failed|Executed|DEWEE-SCREENS|\*\* TEST" "$log" | grep -v CHHapticPattern | cut -c1-1800 || true
if [ "$status" -ne 0 ]; then tail -n 20 "$log" | cut -c1-600; fi
echo "$(find "$shots" -name '*.png' | wc -l | tr -d ' ') pictures in $shots"
exit "$status"
