#!/bin/sh
# Builds AudioTimeMachine.zip (the plugin folder as AudioTimeMachine/, with the licence, which Lyrion's installer unpacks into Plugins/AudioTimeMachine) and
# prints its sha1, the checksum repo.xml carries. Usage: tools/build-zip.sh [out-dir]
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$here/dist}
mkdir -p "$out"
out=$(cd "$out" && pwd)   # absolute: the zip is written from two folders
rm -f "$out/AudioTimeMachine.zip"
(cd "$here" && zip -qr -X "$out/AudioTimeMachine.zip" AudioTimeMachine -x "*.DS_Store")
# the licence travels with the plugin, as AudioTimeMachine/LICENSE
stage=$(mktemp -d)
mkdir "$stage/AudioTimeMachine" && cp "$here/LICENSE" "$stage/AudioTimeMachine/LICENSE"
(cd "$stage" && zip -q -X "$out/AudioTimeMachine.zip" AudioTimeMachine/LICENSE)
rm -rf "$stage"
sha1sum "$out/AudioTimeMachine.zip" | cut -d' ' -f1
