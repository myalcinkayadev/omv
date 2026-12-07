-- Behavior of the phone prompter's pure parts: its routes, taps and the state the page gets.
-- Run through prompter_test.sh with luajit.

local check = dofile(arg[1] .. "/tests/check.lua")
local prompter = require("prompter")
local recnotes = require("recnotes")

local TOKEN = "abc123DEF456ghi789"
check.that("should make the link", prompter.url("studio.local", 8317, TOKEN) == "http://studio.local:8317/" .. TOKEN)
check.that("should pick the network's address", prompter.lanAddress({ "fe80::1", "127.0.0.1", "169.254.3.4", "192.168.1.20" }) == "192.168.1.20")
check.that("should find no address without one", prompter.lanAddress({ "::1" }) == nil and prompter.lanAddress(nil) == nil)

check.that("should serve the page with the token", prompter.route("/" .. TOKEN, TOKEN).kind == "page" and prompter.route("/" .. TOKEN .. "/", TOKEN).kind == "page")
check.that("should refuse a wrong token", prompter.route("/nope", TOKEN) == nil and prompter.route("/", TOKEN) == nil)
check.that("should refuse a token only begun", prompter.route("/" .. TOKEN:sub(1, 8), TOKEN) == nil)
check.that("should refuse without a token at all", prompter.route("/x", nil) == nil)
local state = prompter.route("/" .. TOKEN .. "/state/7", TOKEN)
check.that("should read the state's version", state.kind == "state" and state.version == 7)
check.that("should read a state without a version", prompter.route("/" .. TOKEN .. "/state", TOKEN).version == 0)
check.that("should read a tap", prompter.route("/" .. TOKEN .. "/tap/swipe-down", TOKEN).gesture == "swipe-down")
check.that("should refuse anything else", prompter.route("/" .. TOKEN .. "/../etc/passwd", TOKEN) == nil)

check.that("should do nothing on a tap when taps are off", prompter.tapAction("off", "tap") == nil)
check.that("should keep on a tap and retake on a swipe", prompter.tapAction("keep", "tap") == "keep" and prompter.tapAction("keep", "swipe-down") == "retake")
check.that("should move the notes with next", prompter.tapAction("next", "tap") == "next" and prompter.tapAction("next", "swipe-down") == "previous")
check.that("should do nothing on a gesture it doesn't know", prompter.tapAction("keep", "shake") == nil)

local steps = recnotes.parse("# Caching\n\nOne. Two. Three. Four. Five. Six. Seven. Eight. Nine.")
local sent = prompter.state(steps, 3, { size = 44, at = "bottom", taps = "keep" }, { phase = "recording", take = 2, kept = 1 }, 5)
check.that("should send a line before the current one and some after", sent.lines[1].text == "One." and sent.lines[2].current and #sent.lines == 1 + 1 + prompter.AFTER)
check.that("should send the place and its heading", sent.index == 3 and sent.count == #steps and sent.heading == "Caching")
check.that("should send the take", sent.phase == "recording" and sent.take == 2 and sent.kept == 1 and sent.version == 5)
check.that("should send the settings", sent.size == 44 and sent.at == "bottom" and sent.taps == true and sent.mirror == false)
local last = prompter.state(steps, #steps, { size = 30, taps = "off" }, nil, 1)
check.that("should stop at the last line", last.lines[#last.lines].current and last.taps == false and last.phase == "off")
check.that("should send no lines without notes", #prompter.state({}, 1, { size = 30 }).lines == 0)

check.that("should send a warning to show", prompter.state({}, 1, { size = 30 }, { warning = "The mic is muted" }).warning == "The mic is muted")

local full = prompter.state({}, 1, { size = 30 }, { problem = "OBS stopped", level = 0.5, keys = "⌃⌥R keep" })
check.that("should send a problem, the meter and the keys", full.problem == "OBS stopped" and full.level == 0.5 and full.keys == "⌃⌥R keep")

check.finish()
