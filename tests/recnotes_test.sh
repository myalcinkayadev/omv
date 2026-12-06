#!/usr/bin/env bash
# Runs the recording notes tests. Hammerspoon is not needed.

source "$(dirname "$0")/lib.sh"

luajit "$REPO_DIR/tests/recnotes_test.lua" "$REPO_DIR"
