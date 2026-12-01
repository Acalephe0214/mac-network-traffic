#!/bin/zsh
# Requires macOS and the Apple Command Line Tools.
set -eu
root=${0:A:h:h}
app=${1:-"$root/build/网络流量.app"}
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
xcrun clang -arch arm64 -arch x86_64 -mmacosx-version-min=12.0 -fobjc-arc \
    -Wall -Wextra -Werror -Wno-unused-parameter -O2 \
    "$root"/src/*.m -framework Cocoa -framework SystemConfiguration \
    -o "$contents/MacOS/NetworkTraffic"
install -m 644 "$root/src/Info.plist" "$contents/Info.plist"
ditto --norsrc --noextattr "$root/resources" "$contents/Resources"
codesign --force --sign - --options runtime --timestamp=none "$app"
codesign --verify --strict "$app"
plutil -lint "$contents/Info.plist"
lipo -archs "$contents/MacOS/NetworkTraffic"
