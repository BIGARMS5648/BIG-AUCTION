#!/bin/sh
# Runs every check of BIG AUCTION. From the repository root:
#
#   sh tests/run.sh
#
# Needs lua5.1 (the Lua version of the game); luacheck is used when installed.
set -e
cd "$(dirname "$0")/.."

for file in $(grep -v '^#' BigAuction/BigAuction.toc | grep -v '^[[:space:]]*$' | tr '\\' '/' | tr -d '\r'); do
  luac5.1 -p "BigAuction/$file"
done
echo "syntax: ok"

lua5.1 tests/run.lua koKR
lua5.1 tests/run.lua enUS

if command -v luacheck >/dev/null 2>&1; then
  luacheck -q BigAuction
else
  echo "luacheck not installed: lint skipped"
fi
