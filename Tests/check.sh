#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case ${1:-} in
    '') exec ./build.sh --tests ;;
    --benchmark) exec ./build.sh --benchmark ;;
    *) echo "Usage: bash Tests/check.sh [--benchmark]" >&2; exit 2 ;;
esac
