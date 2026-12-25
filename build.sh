#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case ${1:-} in
    '') mode=app ;;
    --tests) mode=tests ;;
    --benchmark) mode=benchmark ;;
    *) echo "Usage: ./build.sh [--tests|--benchmark]" >&2; exit 2 ;;
esac
# App and test builds share generated sources, object files and module caches.
mkdir -p .build
exec /usr/bin/lockf -k .build/build.lock /bin/bash Scripts/compile.sh "$mode"
