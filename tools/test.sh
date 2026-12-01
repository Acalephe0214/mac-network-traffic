#!/bin/zsh
set -eu
root=${0:A:h:h}
build="$root/build/tests"
mkdir -p "$build"
flags=(-fobjc-arc -O2 -Wall -Wextra -Werror -Wno-unused-parameter -mmacosx-version-min=12.0 -I"$root/src")
xcrun clang "${flags[@]}" "$root/tools/TrafficCheck.m" "$root/src/NWTraffic.m" -framework Foundation -framework SystemConfiguration -o "$build/traffic"
xcrun clang "${flags[@]}" "$root/tests/NWPublicIPTests.m" "$root/src/NWPublicIP.m" -framework Foundation -o "$build/public-ip"
xcrun clang "${flags[@]}" "$root/tests/NWDashboardTests.m" "$root/src/NWDashboard.m" -framework Cocoa -o "$build/dashboard"
xcrun clang "${flags[@]}" "$root/tests/NWApplicationTests.m" "$root/src/NWTraffic.m" "$root/src/NWDashboard.m" "$root/src/NWPublicIP.m" \
    -framework Cocoa -framework SystemConfiguration -o "$build/application"
"$build/traffic" --synthetic
"$build/public-ip"
"$build/dashboard"
"$build/application"
if [[ "${1:-}" == "--live" ]]; then
    "$build/traffic"
    "$build/public-ip" --live
    "$build/public-ip" --live-fallback
fi
