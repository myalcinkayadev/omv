#!/usr/bin/env bash
# Runs the recording workflow tests. Hammerspoon is not needed.

source "$(dirname "$0")/lib.sh"

luajit "$REPO_DIR/tests/recording_test.lua" "$REPO_DIR"
