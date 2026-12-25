#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
app="拾句.app"
mkdir -p .build/modules .build/AppIcon.iconset "$app/Contents/MacOS" "$app/Contents/Resources"
target="arm64-apple-macos26.0"
clang -target "$target" -O3 -Wall -Wextra -Werror -c Sources/GIF/Encoder.c -o .build/Encoder.o
swiftc -target "$target" -parse-as-library -module-cache-path "$PWD/.build/modules" -O -whole-module-optimization \
  -import-objc-header Sources/GIF/Encoder.h Sources/{Core,App,CLI}/*.swift .build/Encoder.o -o .build/QuoteGIF
swift -module-cache-path "$PWD/.build/modules" Scripts/Icon.swift .build/AppIcon.iconset
cp Scripts/Info.plist "$app/Contents/Info.plist"
cp .build/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp Resources/AlibabaPuHuiTi-3-65-Medium.ttf "$app/Contents/Resources/"
cp .build/QuoteGIF "$app/Contents/MacOS/QuoteGIF"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --identifier local.shiju.QuoteGIF "$app"
codesign --verify --strict "$app"
printf '已构建 %s/%s\n' "$PWD" "$app"
