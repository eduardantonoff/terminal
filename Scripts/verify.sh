#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case ${1:-} in
    ''|--desktop) ;;
    *) echo "Usage: Scripts/verify.sh [--desktop]" >&2; exit 2 ;;
esac
unset OPENAI_API_KEY SATURN_MODEL PHOSHOR_TEST_KEYCHAIN
ulimit -c 0
for tool in git uv tmux python3 swiftc; do
    command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 1; }
done
for file in build.sh Tests/*.sh Scripts/*.sh; do bash -n "$file"; done
for file in Assets/zsh/{.zshenv,.zprofile,.zshrc,*.zsh}; do zsh -fn "$file"; done
./build.sh
./build.sh --tests
if [[ ${1:-} == --desktop ]]; then
    .build/test/shell-check
else
    .build/test/shell-check --core
fi
python3 Tests/saturn_shell.py
python3 Tests/persistence.py
uv --no-config export --locked --script Assets/Saturn/saturn.py --no-header > .build/saturn-requirements.txt
uv --no-config run --python 3.12 --with-requirements .build/saturn-requirements.txt Tests/saturn_test.py
Scripts/verify-bundle.sh
