#!/bin/bash
set -euo pipefail
[[ $# == 2 && -f "$1" && -f "$2" && "$EUID" != 0 ]] || { echo "Usage: bash compare.sh baseline-plugin candidate-plugin" >&2; exit 2; }
src=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp -d "${TMPDIR:-/tmp}/xe-abba.XXXXXXXX")
echo "$out"
clang -O2 -fobjc-arc -framework Foundation -framework Metal -framework QuartzCore -framework IOSurface -framework IOKit "$src/colas.m" -o "$out/queues"
unset LONG_TEST
case ${FORCE_LIST:-default} in
  default) unset NVMTL_USE_LIST ;;
  0|1) export NVMTL_USE_LIST=$FORCE_LIST ;;
  *) exit 2 ;;
esac
export NVMTL_PROCESS_ENV=1 NVMTL_PERF_LOG=1
for id in A1 B1 B2 A2; do
  case $id in A*) export NVMTL_TEST_PLUGIN="$1";; B*) export NVMTL_TEST_PLUGIN="$2";; esac
  NVMTL_LOG_PATH="$out/$id.log" "$out/queues" "$out/$id.json" 0 2>"$out/$id.err"
done
python3 "$src/report.py" "$out"
