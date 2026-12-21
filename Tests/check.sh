#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/test/zsh .build/test/home
cp Assets/zsh/.z* Assets/zsh/zsh-autosuggestions.zsh .build/test/zsh/
swiftc -D SHELL_CHECK -module-cache-path .build/modules -I .build -L .build -lSwiftTerm Sources/*.swift Tests/Smoke.swift -o .build/test/shell-check
