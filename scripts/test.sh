#!/bin/zsh
# Runs unit tests with Command Line Tools only (no Xcode): pins an SDK and loads the swift-testing macro plugin.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SDKROOT:=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export SDKROOT
CLT=/Library/Developer/CommandLineTools
args=(-Xswiftc -load-plugin-library -Xswiftc $CLT/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib)
# Newer Command Line Tools ship swift-testing as a framework outside the SDK; point the compiler and the
# test runner at it when it's there.
F=$CLT/Library/Developer/Frameworks L=$CLT/Library/Developer/usr/lib
[[ -d $F/Testing.framework ]] && args+=(-Xswiftc -F -Xswiftc $F -Xlinker -F -Xlinker $F -Xlinker -rpath -Xlinker $F)
[[ -f $L/lib_TestingInterop.dylib ]] && args+=(-Xlinker -rpath -Xlinker $L)
swift test $args "$@"
