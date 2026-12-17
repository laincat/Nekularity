#!/usr/bin/env bash
# Runs one UI suite on a disposable simulator. The build-for-testing products
# and simulator UDID come from app-build.yml.
set -euo pipefail
cd "$(dirname "$0")/.."

scheme=$1
bundle=$2
variant=$3
: "${RUNNER_TEMP:?}" "${NK_UI_DEVICE:?}" "${NK_UI_DERIVED:?}"
output="$RUNNER_TEMP/$variant"
mkdir -p "$output"
tests="${scheme}UITests"
app="$NK_UI_DERIVED/Build/Products/Debug-iphonesimulator/$scheme.app"

ai_pid=""
cleanup() {
    if [[ -n "$ai_pid" ]]; then kill "$ai_pid" 2>/dev/null || true; fi
    if [[ -s "$output/theme.pid" ]]; then
        kill "$(<"$output/theme.pid")" 2>/dev/null || true
    fi
}
trap cleanup EXIT

case "$variant" in
    legacy-baseline)
        export TEST_RUNNER_NK_LEGACY_CAPTURE=1
        selection=(-only-testing:"$tests/LegacyBaselineTests")
        ;;
    tide-visual)
        selection=(-only-testing:"$tests/NekularityUITests/testVisualComparison")
        ;;
    shared-ui)
        selection=(-skip-testing:"$tests/LegacyBaselineTests"
                   -skip-testing:"$tests/NekularityUITests/testVisualComparison")
        ;;
    *)
        echo "Unknown suite: $variant" >&2
        exit 2
        ;;
esac

xcrun simctl bootstatus "$NK_UI_DEVICE" -b
# Start each suite with an independent app container.
xcrun simctl uninstall "$NK_UI_DEVICE" "$bundle" 2>/dev/null || true
xcrun simctl install "$NK_UI_DEVICE" "$app"
for key in callback_probe video_probe novel_probe privacy_probe; do
    sh scripts/check-seed.sh UITests/Fixtures/seed/plugins.json "UITests/Fixtures/$key.js" "$key"
done
sh scripts/seed-simulator.sh UITests/Fixtures/seed/plugins.json "$bundle" "$NK_UI_DEVICE"

if [[ "$variant" == tide-visual ]]; then
    args=()
    if [[ ${TEST_RUNNER_NK_VISUAL_SINGLE_BOOK:-0} == 1 ]]; then args+=(--single-book); fi
    python3 scripts/seed-visual-comparison.py "$NK_UI_DEVICE" "$bundle" ${args[@]+"${args[@]}"}
    xcrun simctl status_bar "$NK_UI_DEVICE" override --time '9:41' --batteryState discharging --batteryLevel 100
elif [[ "$variant" == legacy-baseline ]]; then
    xcrun simctl status_bar "$NK_UI_DEVICE" override --time '9:41' --batteryState discharging --batteryLevel 100
else
    python3 UITests/Fixtures/standard-ai/serve.py --port 18796 --log "$output/ai.jsonl" >"$output/ai-server.log" 2>&1 &
    ai_pid=$!
    for i in {1..40}; do
        if curl -fsS http://127.0.0.1:18796/events >/dev/null 2>&1; then break; fi
        kill -0 "$ai_pid"
        sleep 0.5
    done
    curl -fsS http://127.0.0.1:18796/events >/dev/null
    NK_SERVE_ONLY=1 NK_PID_FILE="$output/theme.pid" \
        sh scripts/theme-fixture.sh "$NK_UI_DEVICE" | tee "$output/theme-fixture.log"
fi

# Each suite reinstalls the app. Warm that install before XCTest requests its
# background assertion, including the shared suite after screenshot capture.
xcrun simctl launch "$NK_UI_DEVICE" "$bundle"
sleep 5
xcrun simctl terminate "$NK_UI_DEVICE" "$bundle"

# Only a runner launch failure is retried. An assertion failure is immediately red.
for attempt in 1 2 3; do
    result="$output/run-$attempt.xcresult"
    log="$output/run-$attempt.log"
    printf '%s\n' "$result" > "$output/result-path"
    xcrun simctl bootstatus "$NK_UI_DEVICE" -b
    if xcodebuild -project Nekularity.xcodeproj -scheme "$scheme" \
        -destination "platform=iOS Simulator,id=$NK_UI_DEVICE" -jobs 2 \
        -derivedDataPath "$NK_UI_DERIVED" -resultBundlePath "$result" \
        -parallel-testing-enabled NO -testLanguage zh-Hans -testRegion CN \
        test-without-building "${selection[@]}" 2>&1 | tee "$log"; then
        exit 0
    fi
    if ! grep -q 'Lost pending connection to the test runner before launch' "$log" ||
        grep -qE "Test Case '.*' (started|failed)" "$log"; then
        exit 1
    fi
    sleep 5
done
exit 1
