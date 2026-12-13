#!/bin/bash
# Builds FastGrab.exe and a zip to share. Works on macOS, Linux or Windows (Git Bash) with the .NET SDK.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.dotnet:$PATH" DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1

dotnet build -c Release --nologo -v quiet

DIST=dist/FastGrab
rm -rf dist
mkdir -p "$DIST"
cp bin/Release/FastGrab.exe "$DIST/FastGrab.exe"
# Windows Notepad wants CRLF line endings.
sed 's/$/\r/' LICENSE > "$DIST/LICENSE.txt"
sed 's/$/\r/' README.txt > "$DIST/README.txt"
VERSION="$(sed -n 's/.*public const string Version = "\(.*\)";.*/\1/p' Program.cs)"
(cd dist && zip -q -r "FastGrab-Windows-$VERSION.zip" FastGrab)
echo "Built dist/FastGrab/FastGrab.exe and dist/FastGrab-Windows-$VERSION.zip"
