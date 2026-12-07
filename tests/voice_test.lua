-- Behavior of the cloned voice's sums: language codes, fitting new words where old ones were,
-- ffmpeg's filter, and a take's text from its notes.
-- Run through voice_test.sh with luajit.

local check = dofile(arg[1] .. "/tests/check.lua")
local voice = require("voice")

check.that("should take the language from a locale", voice.code("tr-TR") == "tr" and voice.code(nil) == "en")
check.that("should know Chatterbox speaks Turkish", voice.speaks("chatterbox", "tr-TR"))
check.that("should know Chatterbox doesn't speak Icelandic", not voice.speaks("chatterbox", "is-IS"))
check.that("should leave other engines' languages to them", voice.speaks("elevenlabs", "is-IS"))

local same, natural = voice.tempo(2, 2)
check.that("should keep the tempo when the words fit", same == 1 and natural)
local faster, fasterNatural = voice.tempo(2.2, 2)
check.that("should speed slightly longer words up, still natural", math.abs(faster - 1.1) < 1e-9 and fasterNatural)
local squeezed, squeezedNatural = voice.tempo(6, 2)
check.that("should not speed up past twice", squeezed == 2 and not squeezedNatural)
local short = voice.tempo(1, 2)
check.that("should not slow short words down past natural", short == voice.NATURAL.low)
check.that("should keep the tempo without lengths", voice.tempo(0, 2) == 1)

local filter = voice.fixFilter(4, 6, 1.1)
check.that("should mute the old words with a margin", filter:find("between(t,3.960,6.040)", 1, true) ~= nil)
check.that("should place the new words where the old began", filter:find("adelay=4000|4000", 1, true) ~= nil)
check.that("should mix the new words over the rest", filter:find("amix=inputs=2:duration=first", 1, true) ~= nil)

local steps = { { text = "Caching", heading = 1 }, { text = "One." }, { text = "Two." }, { text = "Three." } }
check.that("should say the steps a take covered, without headings", voice.takeText(steps, 1, 3) == "One. Two.")
check.that("should stay inside the steps", voice.takeText(steps, 3, 99) == "Two. Three.")

local rows = voice.rows({ { start = 72, text = "hello" } }, function(seconds) return "t" .. seconds end)
check.that("should list what a take says with its time", rows[1].label == "hello" and rows[1].hint == "t72" and rows[1].id == "1")

check.finish()
