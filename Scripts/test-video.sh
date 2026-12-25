#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/modules
target="arm64-apple-macos26.0"
clang -target "$target" -O3 -Wall -Wextra -Werror -c Sources/GIF/Encoder.c -o .build/VideoTestEncoder.o
swiftc -target "$target" -parse-as-library -module-cache-path "$PWD/.build/modules" -D CHECK_UI -O \
  -import-objc-header Sources/GIF/Encoder.h Sources/{Core,App,CLI}/*.swift Tests/Integration.swift \
  .build/VideoTestEncoder.o -o .build/VideoTests
.build/VideoTests
