#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h:h}"
cd "$ROOT/Mosquito-finder"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mosquito-regression.XXXXXX")"
xcrun swiftc -parse-as-library -module-cache-path "${TMPDIR:-/tmp}/mosquito-stationary-swift-cache" \
    Models/{Models,StationaryDetectionModels}.swift \
    Domain/{TriggerEvaluator,TargetCoordinator}.swift Vision/*.swift \
    "$ROOT/tests/ScanRegression.swift" -o "$WORK/scan-regression"
"$WORK/scan-regression"
zsh "$ROOT/tests/run_stationary_detector_harness.sh"
