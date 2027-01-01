#!/bin/bash
# Builds and runs all tests. The ones that move the mouse or measure time run on their own, or they fail now and then.
set -euo pipefail
cd "$(dirname "$0")/.."
# Core ML warns about a priority inversion inside Apple's code, and XCTest then hangs for good while it looks up where the warning came from.
export TEST_RUNNER_XCTDisableRuntimeIssues=1

# The last option keeps a failing test from stalling for minutes.
options=(-scheme Photopus -destination 'platform=macOS,arch=arm64' -derivedDataPath build/debug -collect-test-diagnostics never)
only=() skip=()
for suite in $(grep -hoE '^(final )?(struct|class|actor) [A-Za-z]*(Speed|Canvas|EditorTests|WelcomeTests)[A-Za-z]*' PhotopusTests/*.swift | awk '{print $NF}'); do
    only+=("-only-testing:PhotopusTests/$suite")
    skip+=("-skip-testing:PhotopusTests/$suite")
done

xcodebuild build-for-testing -quiet "${options[@]}"
run() {
    echo "== $1"
    if ! xcodebuild test-without-building "${options[@]}" "${@:2}" > "build/$1.log" 2>&1; then failed=1; fi
    grep -E '✘|Fatal error|Test run with' "build/$1.log" || { failed=1; tail -5 "build/$1.log"; }
}
failed=0
run most "${skip[@]}"
# One at a time: these click, and clicks from two tests at once get lost.
run alone -parallel-testing-enabled NO "${only[@]}"
exit $failed
