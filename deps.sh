#!/bin/sh
# Fetches decoder sources. They are compiled as part of the app.
set -e
mkdir -p deps && cd deps
curl -fsSLO https://raw.githubusercontent.com/mackron/dr_libs/master/dr_flac.h
git clone -q --depth 1 -b v1.3.5 https://github.com/xiph/ogg
git clone -q --depth 1 -b v1.5.2 https://github.com/xiph/opus
git clone -q --depth 1 -b v0.12 https://github.com/xiph/opusfile
