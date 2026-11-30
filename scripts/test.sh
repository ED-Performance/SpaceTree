#!/bin/zsh
# Runs the unit tests. With only the Command Line Tools, Swift Testing's macro plugin must be
# passed explicitly; with Xcode selected plain `swift test` works.
set -euo pipefail
cd "$(dirname "$0")/.."
PLUGINS=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
if [[ "$(xcode-select -p)" != *Xcode*.app* && -d "$PLUGINS" ]]; then
  export SDKROOT=$(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.*.sdk | sort -V | tail -1)
  swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
else
  swift test "$@"
fi
