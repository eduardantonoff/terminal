#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/test/zsh .build/test/home
cp Assets/zsh/.z* Assets/zsh/assist.zsh Assets/zsh/commands.txt Assets/zsh/zsh-autosuggestions.zsh .build/test/zsh/
cp Assets/zsh/saturn.zsh Assets/Saturn/saturn.py Assets/Saturn/saturn.py.lock .build/test/zsh/
. Assets/syntax.sh
bash -e Assets/grammars.sh .build/test
swiftc "${syntax[@]}" -D SHELL_CHECK -module-cache-path .build/modules -I .build -L .build -lSwiftTerm Sources/*.swift Tests/Smoke.swift -o .build/test/shell-check
