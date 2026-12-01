#!/bin/sh
set -eu
test_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
src_dir="$test_dir/../src"
result_dir=${1:-"$test_dir/../build/dashboard-checks"}
mkdir -p "$result_dir"
xcrun clang -mmacosx-version-min=12.0 -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter \
    -I"$src_dir" "$test_dir/NWDashboardTests.m" "$src_dir/NWDashboard.m" \
    -framework Cocoa -o "$result_dir/check"
"$result_dir/check" "$result_dir"
