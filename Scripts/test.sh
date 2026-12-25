#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build/modules
target="arm64-apple-macos26.0"
clang -target "$target" -O3 -Wall -Wextra -Werror -c Sources/GIF/Encoder.c -o .build/TestEncoder.o
swiftc -target "$target" -parse-as-library -module-cache-path "$PWD/.build/modules" \
 -import-objc-header Sources/GIF/Encoder.h Sources/{Core,CLI}/*.swift Tests/Regression.swift .build/TestEncoder.o -o .build/Regression
.build/Regression
