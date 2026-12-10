#!/bin/zsh
# Runs the unit tests. With only the Command Line Tools, Swift Testing's macro plugin must be
# passed explicitly and the macOS 26 SDK is required; with Xcode selected plain `swift test` works.
set -euo pipefail
cd "$(dirname "$0")/.."
PLUGINS=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
if [[ "$(xcode-select -p 2>/dev/null)" != *.app/* ]]; then
  SDK=$(print -l /Library/Developer/CommandLineTools/SDKs/MacOSX26.*.sdk(N) | sort -V | tail -1)
  [[ -n "$SDK" ]] || { echo "No macOS 26 SDK found: install the Command Line Tools with the macOS 26 SDK, or Xcode." >&2; exit 1; }
  export SDKROOT="$SDK"
  if [[ -d "$PLUGINS" ]]; then
    swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
  else
    swift test "$@"
  fi
else
  swift test "$@"
fi
