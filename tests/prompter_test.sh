#!/usr/bin/env bash
# Runs the phone prompter tests. Hammerspoon is not needed.

source "$(dirname "$0")/lib.sh"

luajit "$REPO_DIR/tests/prompter_test.lua" "$REPO_DIR"
