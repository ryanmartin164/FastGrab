#!/bin/bash
# Builds the two test helpers into build/tools. They are for testing FastGrab during development. They are not
# part of the app, and build.sh does not put them in the zip to share.
#   build/tools/post <notification name>   tells a FastGrab started with --debug what to do
#   build/tools/winlist <process id>       lists the windows that program has on screen
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p build/tools
for tool in post winlist; do
  swiftc -O "scripts/$tool.swift" -o "build/tools/$tool"
  echo "Built build/tools/$tool"
done
