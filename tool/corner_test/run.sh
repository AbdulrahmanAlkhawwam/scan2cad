#!/usr/bin/env bash
# Test the camera-image corner finder on rendered room pictures (no phone needed).
#   tool/corner_test/run.sh [python-with-numpy] [count]
set -euo pipefail
cd "$(dirname "$0")/../.."
PY=${1:-python3}
N=${2:-60}
OUT=build/corner_test
KOTLINC=${KOTLINC:-/snap/android-studio/current/plugins/Kotlin/kotlinc/bin/kotlinc}
export JAVA_HOME=${JAVA_HOME:-/snap/android-studio/current/jbr}
mkdir -p "$OUT"
"$PY" -I tool/corner_test/render.py "$OUT/pics" "$N"
"$KOTLINC" -nowarn \
  packages/ar_flutter_plugin_2/android/src/main/kotlin/com/uhg0/ar_flutter_plugin_2/CornerFinder.kt \
  tool/corner_test/Main.kt -include-runtime -d "$OUT/corner.jar" 2>&1 | grep -v "^warning" || true
"$JAVA_HOME/bin/java" -cp "$OUT/corner.jar" MainKt "$OUT/pics" "${HALF:-90}"
