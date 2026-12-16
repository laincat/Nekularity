#!/usr/bin/env bash
# Host builds the candidate from this checkout and supplies a disposable simulator.
set -euo pipefail
: "${RUNNER_TEMP:?}" "${NK_UI_DEVICE:?}" "${NK_UI_DERIVED:?}" "${NK_DRAG_BASE:?}"
[[ $NK_DRAG_BASE =~ ^[[:xdigit:]]{40}$ ]] || { echo 'Expected a full baseline commit SHA' >&2; exit 2; }
[[ $NK_UI_DEVICE =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]] || { echo 'Expected a disposable simulator UDID' >&2; exit 2; }

cd "$(dirname "$0")/.."
root=$PWD
output=$RUNNER_TEMP/board-drag-comparison
work=$(mktemp -d "$RUNNER_TEMP/board-drag-work.XXXXXX")
base=$work/baseline
project=Nekularity.xcodeproj
lock=$project/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
packages=$NK_UI_DERIVED/SourcePackages
seed=$root/UITests/Fixtures/seed/plugins.json
bundle=com.laincat.nekularity
test=NekularityUITests/NekularityUITests/testBoardDragOrderSurvivesRelaunch
device=$NK_UI_DEVICE
common=(-project "$project" -scheme Nekularity -jobs 2)
mkdir "$output"
mkdir "$output/candidate" "$output/baseline"

prepare_baseline() {
    if ! git cat-file -e "$NK_DRAG_BASE^{commit}" 2>/dev/null; then
        git fetch --no-tags --depth=1 origin "$NK_DRAG_BASE"
    fi
    git worktree add --detach "$base" "$NK_DRAG_BASE"
    cd "$base"
    git rev-parse HEAD > "$output/baseline/commit.txt"
    [[ $(<"$output/baseline/commit.txt") == "$(printf '%s' "$NK_DRAG_BASE" | tr A-F a-f)" ]]
    # Older test suites still call requireBehavior and define BehaviorFailure in
    # their gate. Keep those helpers for their other cases without redeclaring it.
    cp "$root/UITests/"{NekularityUITests,SectionControl}.swift UITests/
    if [[ -f UITests/BehaviorFailure.swift ]] || ! grep -q 'struct BehaviorFailure' UITests/*.swift; then
        cp "$root/UITests/BehaviorFailure.swift" UITests/
    fi
    mkdir -p Vendor
    cp -R "$root/Vendor/VeneraCatCore.xcframework" Vendor/
    cp "$root/Vendor/CoreRevision.txt" Vendor/
    xcodegen generate
    mkdir -p "$(dirname "$lock")"
    cp "$root/$lock" "$lock"
    xcodebuild "${common[@]}" -destination 'generic/platform=iOS Simulator' \
        -derivedDataPath "$work/derived" -clonedSourcePackagesDirPath "$packages" \
        -onlyUsePackageVersionsFromResolvedFile -skipPackageUpdates \
        COMPILER_INDEX_STORE_ENABLE=NO build-for-testing
    cmp "$root/$lock" "$lock"
}

run_case() {
    local label=$1 derived=$2 dir=$output/$1
    if [[ $label == baseline ]]; then prepare_baseline; fi
    git diff --exit-code HEAD -- App Sources Package.swift
    git rev-parse HEAD > "$dir/commit.txt"
    cp "$lock" "$dir/Package.resolved"
    cp Vendor/CoreRevision.txt "$dir/"
    python3 - "$lock" "$packages/checkouts" > "$dir/package-revisions.txt" <<'PY'
import json
import subprocess
import sys
from pathlib import Path

pins = json.loads(Path(sys.argv[1]).read_text())['pins']
checkouts = {p.name.lower(): p for p in Path(sys.argv[2]).iterdir()}
if not any(pin['identity'].lower() == 'aetherengine' for pin in pins):
    sys.exit('Missing candidate AetherEngine pin')
for pin in pins:
    checkout = checkouts[pin['identity'].lower()]
    revision = subprocess.check_output(['git', '-C', checkout, 'rev-parse', 'HEAD'], text=True).strip()
    print(pin['identity'], revision)
    if revision != pin['state']['revision']:
        sys.exit(f'{checkout} differs from Package.resolved')
    subprocess.run(['git', '-C', checkout, 'diff', '--exit-code', 'HEAD'], check=True)
PY
    shasum -a 256 UITests/{NekularityUITests,SectionControl}.swift "$seed" > "$dir/inputs.sha256"
    xcodebuild -version > "$dir/environment.txt"
    sw_vers >> "$dir/environment.txt"
    printf 'Device %s\nLanguage zh-Hans\nRegion CN\n' "$device" >> "$dir/environment.txt"

    # Erase the full device, including preferences and keychain, before each run.
    xcrun simctl bootstatus "$device" -b
    xcrun simctl shutdown "$device"
    xcrun simctl erase "$device"
    xcrun simctl bootstatus "$device" -b
    xcrun simctl ui "$device" appearance light
    xcrun simctl ui "$device" appearance >> "$dir/environment.txt"
    xcrun simctl list devices --json > "$dir/devices.json"
    xcrun simctl status_bar "$device" override --time '9:41' --batteryState discharging --batteryLevel 100
    xcrun simctl install "$device" "$derived/Build/Products/Debug-iphonesimulator/Nekularity.app"
    (cd "$root" && sh scripts/check-seed.sh "$seed")
    sh "$root/scripts/seed-simulator.sh" "$seed" "$bundle" "$device"
    TEST_RUNNER_NK_DRAG_KEEP=1 xcodebuild "${common[@]}" -derivedDataPath "$derived" \
        -clonedSourcePackagesDirPath "$packages" -onlyUsePackageVersionsFromResolvedFile -skipPackageUpdates \
        -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
        -testLanguage zh-Hans -testRegion CN -resultBundlePath "$dir/run.xcresult" \
        -only-testing:"$test" test-without-building
}

collect() {
    local dir=$1 result=$1/run.xcresult
    xcrun xcresulttool get test-results summary --path "$result" > "$dir/summary.json"
    xcrun xcresulttool get test-results tests --path "$result" > "$dir/tests.json"
    xcrun xcresulttool export attachments --path "$result" --output-path "$dir/attachments"
    python3 - "$dir/summary.json" <<'PY'
import json
import sys
from pathlib import Path

summary = json.loads(Path(sys.argv[1]).read_text())
if [summary[k] for k in ('passedTests', 'failedTests', 'skippedTests')] != [1, 0, 0]:
    sys.exit('Expected exactly one passing board drag case')
PY
}

# Keep errexit active inside each arm, even when the other arm fails. Calling
# run_case in an if condition would suppress errexit throughout the function.
failed=0
for label in candidate baseline; do
    derived=$NK_UI_DERIVED
    if [[ $label == baseline ]]; then derived=$work/derived; fi
    dir=$output/$label
    set +e
    (set -e; run_case "$label" "$derived") 2>&1 | tee "$dir/run.log"
    run_status=("${PIPESTATUS[@]}")
    (set -e; collect "$dir") > "$dir/collection.log" 2>&1
    evidence=$?
    set -e
    printf '%s run=%s log=%s evidence=%s\n' "$label" "${run_status[0]}" "${run_status[1]}" "$evidence" | tee -a "$output/status.txt"
    if (( run_status[0] || run_status[1] || evidence )); then failed=1; fi
done
# Read what each XCTest process actually saw. Preserve all available phases
# even if one runner exited before recording its next order.
if ! python3 - "$output" <<'PY'
import json
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
initial = []
for arm in ('candidate', 'baseline'):
    orders = {}
    lines = (root / arm / 'run.log').read_text(errors='replace').splitlines()
    # swiftc diagnostics can quote the print statements while building the baseline.
    markers = [line for line in lines if line.startswith('NK_BOARD_')]
    (root / arm / 'board.log').write_text('\n'.join(markers) + '\n')
    for line in markers:
        match = re.search(r'\bNK_BOARD_(INITIAL|AFTER_DRAG|AFTER_RELAUNCH)=(.*)$', line)
        if match:
            orders.setdefault(match[1], []).append(match[2].strip())
    (root / arm / 'orders.json').write_text(json.dumps(orders, indent=2) + '\n')
    initial.append(orders.get('INITIAL', []))
if any(len(values) != 1 or not values[0] for values in initial):
    verdict = 'missing or ambiguous initial order'
elif initial[0] != initial[1]:
    verdict = 'initial orders differ'
else:
    verdict = 'initial orders match'
with (root / 'status.txt').open('a') as report:
    print(f'{verdict}: candidate={initial[0]}, baseline={initial[1]}', file=report)
print(verdict)
sys.exit(int(verdict != 'initial orders match'))
PY
then failed=1; fi
if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    { echo '### Board drag comparison'; echo; sed 's/^/- /' "$output/status.txt"; } >> "$GITHUB_STEP_SUMMARY"
fi
exit "$failed"
