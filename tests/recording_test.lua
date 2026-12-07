-- Behavior of recording workflows: reading ~/.config/omv/recording, merging workflows, takes,
-- and the text of chapters, captions and the list of takes to join.
-- Run through recording_test.sh with luajit.

local check = dofile(arg[1] .. "/tests/check.lua")
local recording = require("recording")

-- Reading the file
local empty = recording.parse(nil)
check.that("should have no problems without a file", #empty.problems == 0)
check.that("should list omv's own workflows without a file", #recording.names(empty) == #recording.BUILTIN_ORDER)

local list = recording.parse([[
# my course
folder = ~/Course/{lesson}
countdown = 5

[workflow code]
font size = 24
hide = Slack, Messages

[workflow demo]   # my own
like = code
scene 2 = Face
after = join, captions, run
run = ~/bin/upload.sh

[keys]
retake = ctrl-alt-z
after keep = ~/bin/sync.sh

[voice]
engine = elevenlabs
languages = tr-TR, en-US
]])
check.that("should read a file without problems", #list.problems == 0)
check.that("should add a new workflow after omv's", recording.names(list)[#recording.names(list)] == "demo")
check.that("should change a key", list.keys.retake == "ctrl-alt-z")
check.that("should keep the other keys", list.keys.keep == recording.KEYS.keep)
check.that("should read the step after keeping a take", list.afterKeep == "~/bin/sync.sh")
check.that("should read the voice engine", list.voice.engine == "elevenlabs")
check.that("should read the languages in order", list.voice.languages[1] == "tr-TR" and list.voice.languages[2] == "en-US")

local code = recording.resolve(list, "code")
check.that("should keep omv's settings for a workflow the file changes", code.recorder == "obs" and code.scene == "Screen + camera")
check.that("should take the file's setting over omv's", code.fontSize == 24)
check.that("should take the file's top lines for every workflow", code.countdown == 5 and code.folder == "~/Course/{lesson}")
check.that("should read a list of apps", code.hide[1] == "Slack" and code.hide[2] == "Messages")

local demo = recording.resolve(list, "demo")
check.that("should start a workflow from the one it is like", demo.fontSize == 24 and demo.recorder == "obs")
check.that("should add its own settings to the one it is like", demo.scenes[2] == "Face" and demo.run == "~/bin/upload.sh")
check.that("should read after steps", demo.after[3] == "run")
check.that("should name the resolved workflow", demo.name == "demo")
check.that("should not change omv's own workflow when resolving", recording.BUILTIN.code.fontSize == 22)

local quick = recording.resolve(empty, "quick")
check.that("should resolve omv's own workflow without a file", quick.recorder == "mac" and quick.takes == "off")
local live = recording.resolve(empty, "live")
check.that("should have no takes for a recorder that doesn't record", live.takes == "off")

local missing, reason = recording.resolve(empty, "nope")
check.that("should refuse an unknown workflow", missing == nil and reason == "no workflow named nope")
local loop = recording.parse("[workflow a]\nlike = b\n[workflow b]\nlike = a\n")
local looped, loopReason = recording.resolve(loop, "a")
check.that("should refuse a workflow like itself", looped == nil and loopReason:find("like itself") ~= nil)
local dangling = recording.parse("[workflow a]\nlike = gone\n")
local _, danglingReason = recording.resolve(dangling, "a")
check.that("should name the missing workflow it is like", danglingReason == "workflow a is like gone, which doesn't exist")

local function problemFor(text)
  return recording.parse(text).problems[1]
end
check.that("should name the line of an unknown setting", problemFor("[workflow a]\n\ncolour = red\n") == "line 3: unknown setting colour")
check.that("should refuse an unknown recorder", problemFor("recorder = vlc\n"):find("recorder is obs") ~= nil)
check.that("should refuse an unknown aspect", problemFor("aspect = 2:1\n"):find("aspect is") ~= nil)
check.that("should refuse a countdown over 10", problemFor("countdown = 30\n"):find("countdown") ~= nil)
check.that("should refuse an unknown after step", problemFor("after = join, upload\n"):find("not upload") ~= nil)
check.that("should refuse an unknown section", problemFor("[profile x]\n"):find("unknown section") ~= nil)
check.that("should refuse a workflow named twice", problemFor("[workflow a]\n[workflow a]\n") == "line 2: workflow a is already on line 1")
check.that("should refuse a key it can't read", problemFor("[keys]\nkeep = hyper-x\n"):find("isn't a key") ~= nil)
check.that("should refuse an unknown action", problemFor("[keys]\njump = ctrl-alt-j\n") == "line 2: no action named jump")
check.that("should refuse a line without =", problemFor("[workflow a]\nfit\n") == "line 2: expected name = value")
check.that("should refuse an unknown voice engine", problemFor("[voice]\nengine = siri\n"):find("engine is") ~= nil)
check.that("should keep a # inside a value's path", recording.parse("folder = ~/a#b\n").top.folder == "~/a#b")
check.that("should turn notes off", recording.resolve(recording.parse("[workflow code]\nnotes = off\n"), "code").notes == false)
check.that("should read music leave as not pausing", recording.parse("music = leave\n").top.music == false)

-- Keys
local key = recording.parseKey("ctrl-alt-x")
check.that("should read a key's modifiers", key.mods[1] == "ctrl" and key.mods[2] == "alt" and key.key == "x")
check.that("should read a key without modifiers", recording.parseKey("pagedown").key == "pagedown")
check.that("should refuse an unknown modifier", recording.parseKey("hyper-x") == nil)
check.that("should label a key for the key list", recording.keyLabel("ctrl-alt-x") == "Ctrl+Option+X")
check.that("should label a named key", recording.keyLabel("pagedown") == "Pagedown")

-- Takes
check.that("should fill the lesson and ~ into the folder",
  recording.folder({ folder = "~/Course/{lesson}", name = "code" }, "03 Caching", "/Users/me", 0) == "/Users/me/Course/03 Caching")
check.that("should fill the workflow into the folder",
  recording.folder({ folder = "/v/{workflow}/", name = "code" }, "x", "/h", 0) == "/v/code")
check.that("should keep a slash in a lesson's name out of the path", recording.safeName("a/b") == "a-b")
check.that("should name a lesson without a name", recording.safeName("  ") == "Lesson")
check.that("should name takes with two digits", recording.takeName(3) == "take-03")
check.that("should start at take 1 in an empty folder", recording.nextTake({}) == 1)
check.that("should continue after the highest take, scrapped ones included",
  recording.nextTake({ "take-01.mov", "take-04.mp4", "notes.md", "take-02.mov" }) == 5)
local kept = recording.keptTakes({ "take-10.mov", "take-02.mov", "take-02.marks", "joined.mov", "take-01.mp4" })
check.that("should list kept takes in number order", #kept == 3 and kept[1] == "take-01.mp4" and kept[3] == "take-10.mov")

-- Text
check.that("should write chapter times under an hour as mm:ss", recording.clock(75) == "01:15")
check.that("should write chapter times over an hour as hh:mm:ss", recording.clock(3725) == "01:02:05")
check.that("should write SRT times", recording.srtTime(62.345) == "00:01:02,345")
local chapters = recording.chapters({
  { duration = 60, title = "Intro" },
  { duration = 120, marks = { { at = 30, title = "Caching" } } },
})
check.that("should start chapters at 00:00 and add each take's length", chapters == "00:00 Intro\n01:00 Part 2\n01:30 Caching\n")
local srt = recording.srt({
  { start = 0, finish = 2.5, text = "Hello" },
  { start = 3, finish = 6, text = "   " },
  { start = 6, finish = 9, text = "a cache keeps the answers to questions you asked before close at hand" },
})
check.that("should number SRT cues and skip empty ones", srt:find("^1\n00:00:00,000 %-%-> 00:00:02,500\nHello\n\n2\n") ~= nil)
check.that("should wrap a long caption line", srt:find("before\nclose") ~= nil or srt:find("\n[^\n]+\n[^\n]+\n$") ~= nil)
check.that("should quote takes for ffmpeg", recording.concatList({ "/a/take-01.mov", "/a/it's.mov" }) == "file '/a/take-01.mov'\nfile '/a/it'\\''s.mov'\n")
local marks = recording.parseMarks(recording.marksText({ { at = 1.5, kind = "mark", title = "Caching" }, { at = 9, kind = "retake" } }))
check.that("should read back the marks it writes", #marks == 2 and marks[1].title == "Caching" and marks[2].kind == "retake" and marks[2].at == 9)

local meta = recording.ffmetadata({ { duration = 10, marks = { { at = 4, title = "A=B" }, { at = 6, kind = "retake" } } }, { duration = 5 } })
check.that("should start the metadata file as ffmpeg wants", meta:find("^;FFMETADATA1\n") ~= nil)
check.that("should end a chapter where the next starts", meta:find("START=0\nEND=4000\ntitle=Part 1") ~= nil)
check.that("should escape = in a chapter title", meta:find("title=A\\=B") ~= nil)
check.that("should leave retakes out of the chapters", select(2, meta:gsub("%[CHAPTER%]", "")) == 3)
check.that("should end the last chapter at the end", meta:find("START=10000\nEND=15000") ~= nil)
check.that("should read omv's own template without problems", #recording.parse(recording.TEMPLATE).problems == 0)

-- Stage
local fitted = recording.fitFrame({ x = 0, y = 38, w = 1512, h = 944 }, "16:9")
check.that("should fit 16:9 in a laptop screen below the notch", fitted.w == 1512 and fitted.h == 850 and fitted.y == 38 + 47)
local tall = recording.fitFrame({ x = 0, y = 0, w = 1000, h = 1000 }, "9:16")
check.that("should fit a tall aspect by height", tall.h == 1000 and tall.w == 562)
check.that("should keep the frame for any aspect", recording.fitFrame({ x = 1, y = 2, w = 3, h = 4 }, "any").w == 3)

-- Commands
local names = recording.names(empty)
check.that("should read a workflow and lesson", recording.command({ "code", "03", "Caching" }, names).lesson == "03 Caching")
check.that("should read an action", recording.command({ "retake" }, names).action == "retake")
check.that("should read a scene", recording.command({ "scene", "2" }, names).scene == 2)
check.that("should toggle without words", recording.command({}, names).action == "toggle")
check.that("should refuse an unknown word", select(2, recording.command({ "dance" }, names)) == "no workflow or action named dance")

-- Bar
check.that("should show nothing while off", recording.barText(nil) == nil)
check.that("should show the take while recording", recording.barText({ workflow = "code", phase = "recording", take = 3 }) == "● take 3")
check.that("should show kept takes between takes", recording.barText({ workflow = "code", phase = "idle", take = 4, kept = 2 }) == "code · 2 kept")

-- The Recording card's editor
local edited = recording.resolve(recording.parse("[workflow code]\nlike = lecture\nnotes follow = voice\n"), "code")
check.that("should read notes follow", edited.notesFollow == "voice")
check.that("should refuse a notes follow it doesn't know", recording.parse("notes follow = eyes\n").problems[1] ~= nil)
local rows = recording.editRows(edited)
check.that("should list each setting with its value", rows[1].id == "recorder" and rows[1].hint:find(edited.recorder, 1, true) ~= nil)
check.that("should step to the next value", recording.stepValue("takes", "files", 1) == "marks")
check.that("should wrap at the ends", recording.stepValue("takes", "files", -1) == "off" and recording.stepValue("takes", "off", 1) == "files")
check.that("should step a font size from omv's to the first", recording.stepValue("font size", nil, 1) == 14)
check.that("should step back to omv's font size", recording.stepValue("font size", 14, -1) == false)
check.that("should step the stage through the screens", recording.stepValue("stage", "laptop", 1, { "laptop", "DELL" }) == "DELL")
check.that("should know no setting it can't edit", recording.stepValue("run", "x", 1) == nil and recording.fieldOf("font size") == "fontSize")

local saved = recording.setSetting("# mine\n[workflow code]\ntakes = files # a comment\n", "code", "takes", "marks")
check.that("should change a workflow's setting and keep its comment", saved:find("takes = marks # a comment", 1, true) ~= nil and saved:find("# mine", 1, true) ~= nil)
check.that("should add a section for a built-in workflow", recording.resolve(recording.parse(recording.setSetting("", "code", "bar", "dot")), "code").bar == "dot")
check.that("should take a line out for omv's value", not recording.setSetting("[workflow code]\nfont size = 20\n", "code", "font size", false):find("font size", 1, true))

local onPhone = recording.resolve(recording.parse("[workflow code]\nnotes on = Phone\nprompter size = 60\nphone taps = keep\n"), "code")
check.that("should read the phone as the notes' place", onPhone.notesOn == "phone" and onPhone.prompterSize == 60 and onPhone.phoneTaps == "keep")
check.that("should start the prompter with omv's defaults", onPhone.prompterPort == 8317 and not onPhone.notesAtSet)
check.that("should refuse taps it doesn't know", recording.parse("phone taps = shake\n").problems[1] ~= nil)
check.that("should refuse a port below 1024", recording.parse("prompter port = 80\n").problems[1] ~= nil)
check.that("should read omv record phone new", recording.command({ "phone", "new" }, names).fresh == true and recording.command({ "phone" }, names).fresh == false)

-- Course
local course = recording.parse("[course]\nname = Architecture\nworkflow = code\nlesson = 01 Intro\nlesson = 02 Caching | talking-head\nlessons = ~/l.txt\nnotes = ~/notes\ndescription for = udemy\n")
check.that("should read the course", course.course.name == "Architecture" and #course.course.lessons == 2 and course.course.lessonsFile == "~/l.txt" and course.course.descriptionFor == "udemy")
check.that("should read a lesson's own workflow", course.course.lessons[2].workflow == "talking-head" and course.course.lessons[2].name == "02 Caching")
check.that("should refuse a description it can't write", recording.parse("[course]\ndescription for = vimeo\n").problems[1] ~= nil)
local lessons = recording.parseLessons("# Week 1\n- 01 Intro\n\n02 Caching | code\n* 03 Queues\n")
check.that("should read a lessons file in order", #lessons == 3 and lessons[1].name == "01 Intro" and lessons[3].name == "03 Queues" and lessons[2].workflow == "code")
local nextOne, at = recording.nextLesson(lessons, function(lesson) return lesson.name == "01 Intro" end)
check.that("should find the first lesson not recorded", nextOne.name == "02 Caching" and at == 2)
check.that("should find none when all are recorded", recording.nextLesson(lessons, function() return true end) == nil)
local notes = { "01-intro.md", "3 queues.md", "caching deep dive.md", "02 Caching.md", "notes.txt" }
check.that("should find a lesson's own notes", recording.findNotes(notes, "02 Caching") == "02 Caching.md")
check.that("should find notes by the lesson's number", recording.findNotes(notes, "03 Queues and streams") == "3 queues.md")
check.that("should find notes by the title", recording.findNotes({ "caching deep dive.md" }, "07 Caching") == "caching deep dive.md")
check.that("should find no notes for another lesson", recording.findNotes(notes, "09 Sharding") == nil)
check.that("should read omv record continue, course and review", recording.command({ "continue" }, names).action == "continue"
  and recording.command({ "review" }, names).action == "review" and recording.command({ "course" }, names).action == "course")

-- Checks while recording
local limits = recording.resolve(recording.parse(""), "code")
check.that("should check by default", limits.checks == true and limits.lowDisk == 5 and limits.silentAfter == 10 and limits.review == true)
local warned = recording.healthWarnings({ freeBytes = 2e9, silentSeconds = 12, skipped = 30, total = 900, micMuted = true, micWas = "MacBook Pro Microphone", micName = "AirPods" }, limits)
local ids = {}
for _, warning in ipairs(warned) do ids[#ids + 1] = warning.id end
check.that("should warn of a full disk, a muted or changed mic, silence and dropped frames", table.concat(ids, ",") == "disk,muted,mic,silent,frames")
check.that("should say how much disk is left", warned[1].text:find("2.0 GB", 1, true) ~= nil)
check.that("should not warn when all is well", #recording.healthWarnings({ freeBytes = 50e9, silentSeconds = 3, skipped = 1, total = 900, micName = "A", micWas = "A" }, limits) == 0)
check.that("should not count a few dropped frames at the start", #recording.healthWarnings({ skipped = 10, total = 100 }, limits) == 0)
check.that("should not warn with the checks at 0", #recording.healthWarnings({ freeBytes = 1, silentSeconds = 99 }, { lowDisk = 0, silentAfter = 0 }) == 0)
local shownAt = {}
check.that("should show a new warning at once", #recording.warningsDue({ { id = "disk" } }, shownAt, 100, 60) == 1)
check.that("should not repeat a warning soon", #recording.warningsDue({ { id = "disk" } }, shownAt, 130, 60) == 0)
check.that("should repeat a warning still true later", #recording.warningsDue({ { id = "disk" } }, shownAt, 161, 60) == 1)
check.that("should read checks off and limits", recording.resolve(recording.parse("checks = off\nlow disk = 20\nsilent after = 0\n"), "code").lowDisk == 20)

-- Take review
local review = recording.reviewRows({ "take-01.mov", "take-02.mov" }, { ["take-01.mov"] = 134 }, { ["take-01.mov"] = "So what is a cache, and why would you want one at all?" })
check.that("should show a take's length and first words", review[1].label == "take-01" and review[1].hint:find("02:14", 1, true) ~= nil and review[1].hint:find("…", 1, true) ~= nil)
check.that("should show a take not yet heard as waiting", review[2].hint == "…")
check.that("should say when nothing was heard", recording.reviewRows({ "a.mov" }, { ["a.mov"] = 5 }, { ["a.mov"] = "" })[1].hint:find("nothing heard", 1, true) ~= nil)

-- Thumbnail and description
check.that("should read times", recording.seconds("1:30") == 90 and recording.seconds("01:02:03") == 3723 and recording.seconds("45") == 45 and recording.seconds("1:x") == nil)
check.that("should read thumbnail at", recording.resolve(recording.parse("thumbnail at = 2:05\n"), "code").thumbnailAt == 125)
check.that("should know the new after steps", #recording.parse("after = join, thumbnail, description\n").problems == 0)
local srtText = "1\n00:00:00,000 --> 00:00:02,000\nCaches keep answers close.\n\n2\n00:00:02,000 --> 00:00:05,000\nThey save a trip.\nEvery time.\n\n3\n00:00:05,000 --> 00:00:07,000\nBut not always!\n"
check.that("should read an SRT as plain text", recording.srtPlain(srtText) == "Caches keep answers close. They save a trip. Every time. But not always!")
local chaptersText = "00:00 Intro\n01:10 Hits\n03:00 Misses\n"
local youtube = recording.description("youtube", { lesson = "03 Caching", course = "Architecture", chapters = chaptersText, transcript = recording.srtPlain(srtText) })
check.that("should title a YouTube description without the number", youtube:match("^[^\n]+") == "Caching | Architecture")
check.that("should start with the first two sentences", youtube:find("Caches keep answers close. They save a trip.\n", 1, true) ~= nil)
check.that("should list YouTube chapters from 00:00", youtube:find("Chapters\n00:00 Intro\n01:10 Hits\n03:00 Misses\n", 1, true) ~= nil)
check.that("should leave out fewer than three chapters", not recording.description("youtube", { lesson = "x", chapters = "00:00 A\n00:30 B\n" }):find("Chapters", 1, true))
local udemy = recording.description("udemy", { lesson = "03 Caching", chapters = chaptersText, summary = "How caches work.\n" })
check.that("should write a Udemy description without times", udemy == "How caches work.\n\nIn this lecture:\n- Intro\n- Hits\n- Misses\n")
check.that("should ask for a description in the transcript's language", recording.describePrompt("udemy", { lesson = "03", transcript = "Merhaba." }):find("Udemy lecture", 1, true) ~= nil)

-- Meter, keys in sight, undo and progress
check.that("should read the meter from silence to loud", recording.meter(-80) == 0 and recording.meter(-12) == 1 and recording.meter(-36) == 0.5 and recording.meter(nil) == 0)
check.that("should turn OBS's peak into dB", math.abs(recording.decibels(1)) < 0.001 and math.floor(recording.decibels(0.1) + 0.5) == -20 and recording.decibels(0) <= -99)
check.that("should pass a mic that hears you", recording.micCheck(-20) == "ok")
check.that("should call a low mic quiet", recording.micCheck(-36) == "quiet")
check.that("should call a mic that heard nothing silent", recording.micCheck(-55) == "silent" and recording.micCheck(nil) == "silent")
check.that("should write keys short", recording.keySymbol("ctrl-alt-r") == "⌃⌥R" and recording.keySymbol("pagedown") == "Pagedown")
check.that("should list the keys in sight", recording.keyStrip(recording.KEYS) == "⌃⌥R keep · ⌃⌥X retake · ⌃⌥M mark · ⌃⌥Z undo scrap · ⌃⌥Q stop")
check.that("should show your own keys", recording.keyStrip(recording.parse("[keys]\nkeep = f13\n").keys):match("^F13 keep") ~= nil)
check.that("should have an undo key", recording.KEYS.undo == "ctrl-alt-z" and recording.command({ "undo" }, names).action == "undo")
check.that("should bring back the newest scrapped take", recording.lastScrapped({ "take-02.mov", "take-10.mov", "take-03.marks", "take-09.mov" }) == "take-10.mov")
check.that("should find none to bring back", recording.lastScrapped({}) == nil)
check.that("should read a progress line", recording.progress("progress\tcaptions 2/5") == "captions 2/5" and recording.progress("03 Caching: joined") == nil)
check.that("should check the mic by default, and read mic check off", recording.resolve(recording.parse(""), "code").micCheck == true
  and recording.resolve(recording.parse("mic check = off\n"), "code").micCheck == false)

check.finish()
