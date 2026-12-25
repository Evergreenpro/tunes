#!/bin/sh
# Installs Theos, the toolchain and the iOS 10.3 SDK into $THEOS (default ~/theos).
set -e
T="${THEOS:-$HOME/theos}"
[ -d "$T/makefiles" ] || git clone -q --depth 1 --recursive --shallow-submodules https://github.com/theos/theos "$T"
mkdir -p "$T/toolchain"
curl -fsSL https://github.com/L1ghtmann/llvm-project/releases/latest/download/iOSToolchain-x86_64.tar.xz | tar xJ -C "$T/toolchain"
S=$(mktemp -d)
git clone -q --depth 1 --filter=blob:none --sparse https://github.com/theos/sdks "$S"
git -C "$S" sparse-checkout set iPhoneOS10.3.sdk
cp -r "$S/iPhoneOS10.3.sdk" "$T/sdks/"
