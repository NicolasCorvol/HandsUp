#!/bin/sh
# Runs the tests. With the Command Line Tools alone (no Xcode), Swift Testing needs explicit paths.
set -eu
cd "$(dirname "$0")/.."
dev=$(xcode-select -p)
fw="$dev/Library/Developer/Frameworks"
if [ -d "$fw/Testing.framework" ]; then
    exec swift test -Xswiftc -F -Xswiftc "$fw" -Xlinker -F -Xlinker "$fw" \
        -Xlinker -rpath -Xlinker "$fw" -Xlinker -rpath -Xlinker "$dev/Library/Developer/usr/lib" "$@"
fi
exec swift test "$@"
