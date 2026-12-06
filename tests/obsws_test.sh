#!/usr/bin/env bash
# Runs the OBS WebSocket message tests. Hammerspoon and OBS are not needed.

source "$(dirname "$0")/lib.sh"

luajit "$REPO_DIR/tests/obsws_test.lua" "$REPO_DIR"
