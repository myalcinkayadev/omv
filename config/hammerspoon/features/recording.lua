-- Recording workflows: pick a workflow and a lesson, and the desk goes quiet, the stage is set,
-- and keys bound only while it's on start, keep and scrap takes, mark chapters, switch scenes
-- and move through the notes. Leaving puts back what it changed and runs the workflow's after
-- steps on the kept takes. The settings live in ~/.config/omv/recording; recording.lua reads
-- them. Each recorder is a file in features/recorders with the same few calls.

local shell = require("shell")
local card = require("card")
local recording = require("recording")
local meeting = require("meeting")
local quiet = require("quiet")
local desk = require("features.desk")
local workspaces = require("workspaces")

local feature = {}

local GHOSTTY_FILE = shell.STATE_DIR .. "/recording-ghostty"
local AFTER = hs.configdir .. "/record-after.sh"
local CLONE = hs.configdir .. "/clone-voice.sh"
local DICTATE = hs.configdir .. "/dictate.sh"
local LAST_LESSON = shell.STATE_DIR .. "/recording-last-lesson"
local voice = require("voice")
local recnotes = require("recnotes")
local dictation = require("dictation")
local ownmic = require("ownmic")

local RECORDERS = {
  mac = "features.recorders.mac",
  obs = "features.recorders.obs",
  app = "features.recorders.none",
  none = "features.recorders.none",
}

-- Set by init.lua: the notes strip, when its module loaded.
feature.notes = nil

-- While a workflow is on: { workflow, lesson, folder, recorder, desk, take, kept, phase,
-- started, marks, notesLine, keys, list }.
local session = nil
local countdownTimer = nil
local healthTimer = nil
local phone = nil
local stageScreen
local dot = nil
local follower = nil

-- Events for ~/.config/omv/hammerspoon.lua: omvRecording.on("take-kept", function(info) … end).
-- begin { workflow, lesson, folder }, take-started { take, file }, take-kept { take, file },
-- take-scrapped { take, file }, mark { at, kind }, leave { workflow, lesson, folder, kept },
-- after-done { folder, ok, message }. A listener's error is shown, never stops the recording.
feature.EVENTS = { "begin", "take-started", "take-kept", "take-scrapped", "mark", "leave", "after-done" }
local listeners = {}

-- Calls fn(info) on event; gives a function that stops it.
function feature.on(event, fn)
  local known = false
  for _, name in ipairs(feature.EVENTS) do known = known or name == event end
  if not known then error("no recording event " .. tostring(event) .. "; there's " .. table.concat(feature.EVENTS, ", "), 2) end
  listeners[event] = listeners[event] or {}
  table.insert(listeners[event], fn)
  return function()
    for index, each in ipairs(listeners[event] or {}) do
      if each == fn then return table.remove(listeners[event], index) end
    end
  end
end

local function emit(event, info)
  for _, fn in ipairs(listeners[event] or {}) do
    local ok, problem = pcall(fn, info or {})
    if not ok then hs.alert.show("Your " .. event .. " listener: " .. tostring(problem), 3) end
  end
end

local function expand(path)
  return (tostring(path or ""):gsub("^~", shell.HOME))
end

local function quote(text)
  return "'" .. tostring(text):gsub("'", "'\\''") .. "'"
end

local function listFolder(folder)
  local names = {}
  local ok, iterator, state = pcall(hs.fs.dir, folder)
  if not ok or not iterator then return names end
  for name in iterator, state do
    if name ~= "." and name ~= ".." then names[#names + 1] = name end
  end
  return names
end

local function writeFile(path, text)
  local file = io.open(path, "w")
  if not file then return false end
  file:write(text)
  file:close()
  return true
end

local function mkdir(path)
  os.execute("/bin/mkdir -p " .. quote(path))
end

-- bar = dot: the bar is hidden on every screen, and a small dot on the notes' screen, never
-- the stage, says the take: red while recording.
local function showDot()
  local stage = session and stageScreen(session.workflow)
  if not (session and session.workflow.bar == "dot" and session.notesScreen and session.notesScreen ~= stage) then
    if dot then dot:delete() end
    dot = nil
    return
  end
  local full = session.notesScreen:fullFrame()
  local recordingNow = session.phase == "recording"
  local label = recordingNow and tostring(session.take) or (session.phase == "countdown" and "…" or (session.kept .. " kept"))
  local width = 34 + 8 * #label
  if not dot then
    dot = hs.canvas.new({ x = 0, y = 0, w = width, h = 22 })
    dot:level(hs.canvas.windowLevels.overlay)
    dot:behavior({ "canJoinAllSpaces", "stationary" })
  end
  dot:frame({ x = full.x + full.w - width - 10, y = full.y + 5, w = width, h = 22 })
  dot:replaceElements(
    { type = "rectangle", action = "fill", roundedRectRadii = { xRadius = 11, yRadius = 11 }, fillColor = { white = 0, alpha = 0.6 } },
    { type = "circle", action = "fill", center = { x = 13, y = 11 }, radius = 5,
      fillColor = recordingNow and { red = 1, green = 0.33, blue = 0.33 } or { white = 0.7 } },
    { type = "text", text = label, frame = { x = 24, y = 3, w = width - 26, h = 18 }, textSize = 12, textColor = { white = 1 } })
  dot:show()
end

-- The phone prompter gets the notes and the take after each change.
local function pushPhone()
  if not (phone and session and session.phone and feature.notes) then return end
  phone.update(feature.notes.steps(), feature.notes.line(),
    { phase = session.phase, take = session.take, kept = session.kept, countdown = session.countingDown, warning = session.warning })
end

local function showBar()
  showDot()
  pushPhone()
  local text = recording.barText(session and {
    workflow = session.workflow.name, phase = session.phase, take = session.take, kept = session.kept,
  } or nil)
  hs.task.new(shell.SKETCHYBAR, nil, {
    "--set", "take", "drawing=" .. (text and "on" or "off"), "label=" .. (text or ""),
    "icon.color=" .. ((session and session.phase == "recording") and "0xffff5555" or "0xffffffff"),
  }):start()
end

-- The screen the workflow records, among the screens plugged in, or the main one.
function stageScreen(workflow)
  local described = require("features.workspaces").screens()
  local found = workspaces.screenOf(workspaces.screenWord(workflow.stage or "main"), described)
  if found then
    for _, screen in ipairs(hs.screen.allScreens()) do
      if screen:name() == found.name then return screen end
    end
  end
  return hs.screen.primaryScreen()
end

local function stageFrame(workflow, screen)
  local frame = screen:frame()
  return recording.fitFrame({ x = frame.x, y = frame.y, w = frame.w, h = frame.h }, workflow.aspect)
end

-- Ghostty's font size while recording: written to a file its config includes, then Ghostty
-- is asked to read its config again.
local function setGhosttyFont(size)
  mkdir(shell.STATE_DIR)
  writeFile(GHOSTTY_FILE, size and ("# Written by omv while a recording workflow is on.\nfont-size = " .. size .. "\n") or "")
  hs.task.new("/usr/bin/pkill", nil, { "-USR2", "-x", "ghostty" }):start()
end

-- Big numbers on the notes' screen, never the stage, counting down to done.
local function countdown(seconds, done)
  if seconds <= 0 then return done() end
  local screen = session.notesScreen or hs.screen.primaryScreen()
  local left = seconds
  session.countingDown = left
  pushPhone()
  local style = { textSize = 96, radius = 24, fadeInDuration = 0, fadeOutDuration = 0.1 }
  hs.alert.show(tostring(left), style, screen, 0.9)
  countdownTimer = hs.timer.doEvery(1, function()
    left = left - 1
    session.countingDown = left > 0 and left or nil
    pushPhone()
    if left <= 0 then
      countdownTimer:stop()
      countdownTimer = nil
      return done()
    end
    hs.alert.show(tostring(left), style, screen, 0.9)
  end)
end

local function notesCall(method, ...)
  if feature.notes and session and session.notesShown then return feature.notes[method](...) end
end

-- notes follow = voice: dictation's helper listens while a take records, and the notes move
-- on when the end of their line is heard. Only what was said since they last moved counts.
local function stopFollow()
  local ending = follower
  follower = nil
  if not ending then return end
  ownmic.set("recording-notes", false)
  if ending.task and ending.task:isRunning() then
    ending.task:setInput("cancel\n")
    hs.timer.doAfter(2, function() if ending.task and ending.task:isRunning() then ending.task:terminate() end end)
  end
end

local function startFollow()
  if not (session and session.notesShown and feature.notes and session.workflow.notesFollow == "voice") then return end
  stopFollow()
  local own = { buffer = "", from = 0 }
  follower = own
  local language = session.list.voice.languages[1] or "en-US"
  own.task = hs.task.new(DICTATE, function()
    own.task = nil
    if follower == own then follower = nil end
  end, function(_, out)
    if follower ~= own or not feature.notes then return true end
    own.buffer = own.buffer .. (out or "")
    for line in own.buffer:gmatch("([^\n]*)\n") do
      local text = line:match("^partial\t(.*)$")
      local message = dictation.parse(line)
      if message and message.kind == "level" and message.level and session
        and dictation.isVoice(dictation.levelOf(message.level)) then
        session.lastVoice = hs.timer.secondsSinceEpoch()
      end
      if text then
        if #text < own.from then own.from = 0 end
        local at, moved = recnotes.follow(feature.notes.steps(), feature.notes.line(), text:sub(own.from + 1))
        if moved then
          feature.notes.goTo(at)
          own.from = #text
        end
      elseif line:match("^problem\t") then
        shell.alert("Notes can't follow your voice: " .. line:gsub("^problem\t", "") .. "; omv's Dictation card gets the language", 3)
      end
    end
    own.buffer = own.buffer:match("([^\n]*)$") or ""
    return true
  end, { "listen", language, "transcriber" })
  ownmic.set("recording-notes", true)
  own.task:start()
end

-- Free space on the volume that holds path, in bytes, or nil.
local function freeBytes(path)
  local best, free = "", nil
  for mount, info in pairs(hs.host.volumeInformation() or {}) do
    if path:sub(1, #mount) == mount and #mount > #best then
      best = mount
      free = info.NSURLVolumeAvailableCapacityForImportantUsageKey or info.NSURLVolumeAvailableCapacityKey
    end
  end
  return free
end

-- A warning on the notes' screen, never the stage, and on the phone.
local function showWarning(text)
  if not session then return end
  session.warning = text
  pushPhone()
  local stage = stageScreen(session.workflow)
  local screen = session.notesScreen ~= stage and session.notesScreen or nil
  if screen then
    hs.alert.show("⚠ " .. text, { textSize = 22, fillColor = { red = 0.55, green = 0.3, blue = 0, alpha = 0.92 } }, screen, 4)
  end
  hs.timer.doAfter(8, function()
    if session and session.warning == text then
      session.warning = nil
      pushPhone()
    end
  end)
end

-- While a take records, every few seconds: the disk, the mic, and OBS's dropped frames.
local function stopHealth()
  if healthTimer then healthTimer:stop() end
  healthTimer = nil
end

local function startHealth()
  stopHealth()
  if not (session and session.workflow.checks) then return end
  local device = hs.audiodevice.defaultInputDevice()
  session.micWas, session.shownWarnings, session.lastVoice = device and device:name(), {}, nil
  healthTimer = hs.timer.doEvery(5, function()
    if not session or session.phase ~= "recording" then return stopHealth() end
    local now = hs.timer.secondsSinceEpoch()
    local input = hs.audiodevice.defaultInputDevice()
    local sample = {
      freeBytes = freeBytes(session.folder), micWas = session.micWas,
      micName = input and input:name(), micMuted = input and input:inputMuted() or false,
    }
    -- Silence is only told when something hears the mic: OBS's meter or the notes following.
    local voiceAt = session.recorder.lastVoice or session.lastVoice
    local hearing = session.recorder.hearsMic or follower ~= nil
    if hearing and session.workflow.voice ~= "clone" then sample.silentSeconds = now - math.max(voiceAt or 0, session.started or now) end
    local function report(extra)
      if not session then return end
      for key, value in pairs(extra or {}) do sample[key] = value end
      for _, warning in ipairs(recording.warningsDue(recording.healthWarnings(sample, session.workflow), session.shownWarnings, now, 60)) do
        showWarning(warning.text)
      end
    end
    if session.recorder.stats then session.recorder.stats(report) else report() end
  end)
end

local function takePath()
  local name = session.workflow.takes == "off" and os.date("Recording %Y-%m-%d at %H.%M.%S") or recording.takeName(session.take)
  return session.folder .. "/" .. name .. "." .. session.recorder.extension
end

-- Starts a take after the countdown.
local function startTake()
  if not session or session.phase ~= "idle" then return end
  if session.workflow.recorder == "app" or session.workflow.recorder == "none" then
    return shell.alert(session.workflow.recorder == "app" and "Record in the slides app; omv keeps the desk quiet" or "This workflow doesn't record", 1.6)
  end
  mkdir(session.folder)
  session.take = recording.nextTake(listFolder(session.folder))
  for _, name in ipairs(listFolder(session.folder .. "/scrapped")) do
    session.take = math.max(session.take, recording.nextTake({ name }))
  end
  session.phase = "countdown"
  session.notesLine = feature.notes and session.notesShown and feature.notes.line() or nil
  showBar()
  countdown(session.workflow.countdown or 0, function()
    if not session then return end
    local path = takePath()
    local screen = stageScreen(session.workflow)
    session.recorder.start(path, { screen = screen, frame = stageFrame(session.workflow, screen), whole = session.workflow.aspect == "any",
      mic = session.workflow.voice ~= "clone" }, function(ok, problem)
      if not session then return end
      if not ok then
        session.phase = "idle"
        showBar()
        return shell.alert(problem or "Couldn't start the recording", 2)
      end
      session.phase, session.started, session.marks, session.path = "recording", hs.timer.secondsSinceEpoch(), {}, path
      showBar()
      startFollow()
      startHealth()
      emit("take-started", { take = session.take, file = path })
    end)
  end)
end

local function elapsed()
  return session.started and (hs.timer.secondsSinceEpoch() - session.started) or 0
end

-- Stops the take; then hands done the file, or nil.
local function stopTake(done)
  if countdownTimer then
    countdownTimer:stop()
    countdownTimer = nil
    session.countingDown = nil
    session.phase = "idle"
    showBar()
    return done(nil)
  end
  if session.phase ~= "recording" then return done(nil) end
  stopFollow()
  stopHealth()
  session.phase = "stopping"
  local marks = session.marks
  session.recorder.stop(function(file)
    if not session then return done(file) end
    session.phase = "idle"
    file = file or session.path
    if file and #marks > 0 then writeFile((file:gsub("%.%w+$", ".marks")), recording.marksText(marks)) end
    showBar()
    done(file)
  end)
end

local function keepTake()
  stopTake(function(file)
    if not session or not file then return end
    session.kept = session.kept + 1
    showBar()
    -- A cloned voice says what the notes covered during the take.
    if session.workflow.voice == "clone" and session.notesShown and feature.notes then
      writeFile((file:gsub("%.%w+$", ".notes")), voice.takeText(feature.notes.steps(), session.notesLine or 1, feature.notes.line()) .. "\n")
    end
    shell.alert("Kept " .. file:match("[^/]+$"), 1.2)
    emit("take-kept", { take = session.take, file = file })
    if session.list.afterKeep then
      hs.task.new("/bin/sh", nil, { "-c", expand(session.list.afterKeep) .. " " .. quote(file) }):start()
    end
  end)
end

-- Scraps the take: its file goes to scrapped/, or away, the notes go back to where it began,
-- and the take starts again.
local function retake()
  if not session then return end
  if session.workflow.takes == "marks" and session.phase == "recording" then
    session.marks[#session.marks + 1] = { at = elapsed(), kind = "retake" }
    session.recorder.mark("retake")
    emit("mark", { at = elapsed(), kind = "retake" })
    return shell.alert("Retake marked", 0.8)
  end
  if session.phase ~= "recording" and session.phase ~= "countdown" then return startTake() end
  stopTake(function(file)
    if not session then return end
    if file then
      emit("take-scrapped", { take = session.take, file = file })
      local marks = file:gsub("%.%w+$", ".marks")
      if session.workflow.scrapped == "delete" then
        os.remove(file)
        os.remove(marks)
      else
        mkdir(session.folder .. "/scrapped")
        os.rename(file, session.folder .. "/scrapped/" .. file:match("[^/]+$"))
        os.rename(marks, session.folder .. "/scrapped/" .. marks:match("[^/]+$"))
      end
    end
    if session.notesLine then notesCall("goTo", session.notesLine) end
    startTake()
  end)
end

local function mark()
  if not session or session.phase ~= "recording" then return end
  session.marks[#session.marks + 1] = { at = elapsed(), kind = "mark", title = feature.notes and session.notesShown and feature.notes.heading() or nil }
  session.recorder.mark("mark")
  emit("mark", { at = elapsed(), kind = "mark" })
  shell.alert("Marked " .. recording.clock(elapsed()), 0.8)
end

local function scene(number)
  if not session then return end
  local name = session.workflow.scenes and session.workflow.scenes[number]
  if not name then return shell.alert("No scene " .. number .. " in this workflow", 1.2) end
  if session.recorder.scene(name) == false then shell.alert("This recorder has no scenes", 1.2) end
end

-- Floats the focused window and fits it to the stage's frame.
local function fit()
  if not session then return end
  local window = hs.window.focusedWindow()
  if not window then return end
  local frame = stageFrame(session.workflow, stageScreen(session.workflow))
  shell.execute(shell.AEROSPACE .. " layout floating", function()
    hs.timer.doAfter(0.05, function() window:setFrame(frame, 0) end)
  end)
end

local function unbindKeys()
  for _, hotkey in ipairs(session and session.keys or {}) do hotkey:delete() end
  if session then session.keys = {} end
end

local ACTIONS = {
  keep = function()
    if session.phase == "recording" then keepTake() elseif session.phase == "idle" then startTake() end
  end,
  retake = retake,
  mark = mark,
  stop = function() feature.leave() end,
  next = function() notesCall("next") end,
  previous = function() notesCall("previous") end,
  fit = fit,
}

local function run(action, number)
  if not session then return end
  if action == "scene" then return scene(number) end
  if ACTIONS[action] then ACTIONS[action]() end
end

local function bindKeys(list)
  session.keys = {}
  for action, text in pairs(list.keys) do
    local key = recording.parseKey(text)
    -- The notes' keys only while notes show, so a clicker's Page Down still reaches the slides.
    local forNotes = action == "next" or action == "previous"
    if key and (not forNotes or session.notesShown) then
      local number = tonumber(action:match("^scene(%d)$") or "")
      local ok, hotkey = pcall(hs.hotkey.bind, key.mods, key.key, function()
        if number then run("scene", number) else run(action) end
      end)
      if ok and hotkey then session.keys[#session.keys + 1] = hotkey end
    end
  end
end

-- The screen the notes go on: notes on, else the camera's, else one that isn't the stage.
local function notesScreen(workflow, stage)
  local word = workflow.notesOn or workflow.cameraOn
  if word then
    local found = workspaces.screenOf(workspaces.screenWord(word), require("features.workspaces").screens())
    if found then
      for _, screen in ipairs(hs.screen.allScreens()) do
        if screen:name() == found.name then return screen end
      end
    end
  end
  for _, screen in ipairs(hs.screen.allScreens()) do
    if screen ~= stage then return screen end
  end
  return stage
end

-- A lesson's notes: the template filled in, or, when no file is there, the Markdown file in
-- its folder with the lesson's number or title. A folder alone is searched the same way.
function feature.notesFor(template, workflow, lesson)
  local path = expand(recording.folder({ folder = template, name = workflow.name }, lesson, shell.HOME, os.time()))
  local attributes = hs.fs.attributes(path)
  if attributes and attributes.mode == "file" then return path end
  local folder = (attributes and attributes.mode == "directory") and path or path:match("^(.*)/[^/]*$")
  local found = folder and recording.findNotes(listFolder(folder), lesson)
  return found and (folder .. "/" .. found) or path
end

-- The course's lessons, in order: the [course] lesson lines, then its lessons file's.
local function courseLessons(list)
  local lessons = {}
  for _, lesson in ipairs(list.course.lessons) do lessons[#lessons + 1] = lesson end
  if list.course.lessonsFile then
    for _, lesson in ipairs(recording.parseLessons(shell.readText(expand(list.course.lessonsFile)))) do lessons[#lessons + 1] = lesson end
  end
  return lessons
end

local function lessonWorkflow(list, lesson)
  return lesson.workflow or list.course.workflow or "lecture"
end

-- Whether a lesson has kept takes in its folder.
local function recorded(list, lesson)
  local workflow = recording.resolve(list, lessonWorkflow(list, lesson))
  if not workflow then return false end
  return #recording.keptTakes(listFolder(recording.folder(workflow, lesson.name, shell.HOME, os.time()))) > 0
end

-- omv record continue: the course's next lesson not yet recorded, with its workflow.
function feature.continue()
  local list = recording.parse(shell.readText(recording.PATH))
  local lessons = courseLessons(list)
  if #lessons == 0 then return shell.alert("No lessons: list them under [course] in ~/.config/omv/recording", 2) end
  local lesson = recording.nextLesson(lessons, function(each) return recorded(list, each) end)
  if not lesson then return shell.alert("Every lesson has takes; omv record course lists them", 2) end
  feature.begin(lessonWorkflow(list, lesson), lesson.name)
end

-- The course's lessons, each marked once it has takes; Enter records one.
function feature.course()
  local list = recording.parse(shell.readText(recording.PATH))
  local lessons = courseLessons(list)
  if #lessons == 0 then return shell.alert("No lessons: list them under [course] in ~/.config/omv/recording", 2) end
  local rows, nextIndex = {}, nil
  for index, lesson in ipairs(lessons) do
    local done = recorded(list, lesson)
    if not done and not nextIndex then nextIndex = index end
    rows[#rows + 1] = { id = tostring(index), icon = done and "󰄬" or "󰻃", tone = done and "ok" or nil, label = lesson.name,
      hint = lessonWorkflow(list, lesson) .. (done and " · recorded" or (index == nextIndex and " · next" or "")) }
  end
  local screen = { prompt = (list.course.name or "Course") .. "…", rows = rows, selected = nextIndex or 1 }
  shell.show("recording-course", shell.centered(shell.MENU_WIDTH + 160, shell.listHeight(#rows, shell.LIST_VISIBLE_ROWS)), card.html(screen), function(message)
    if message.type ~= "choose" then return shell.close() end
    shell.close()
    local lesson = lessons[tonumber(message.id)]
    if lesson then hs.timer.doAfter(0.2, function() feature.begin(lessonWorkflow(list, lesson), lesson.name) end) end
  end)
end

-- notes on = phone: serves the prompter and, the first time or with fresh, shows its link's
-- QR code on a screen that isn't recorded.
function feature.startPhone(fresh)
  if not session then return end
  phone = phone or require("features.prompter")
  local workflow = session.workflow
  local link, problemOrNew = phone.start({
    port = workflow.prompterPort, size = workflow.prompterSize, mirror = workflow.mirror, taps = workflow.phoneTaps,
    at = workflow.notesAtSet and workflow.notesAt or "bottom", fresh = fresh,
    onTap = function(action) run(action) end,
  })
  if not link then return shell.alert(problemOrNew, 3) end
  session.phone = true
  feature.notes.onChange = function() pushPhone() end
  pushPhone()
  if problemOrNew or fresh then phone.showLink(session.notesScreen) else shell.alert("Prompter on the phone · omv record phone shows its link", 1.6) end
end

-- Turns a workflow on for lesson.
function feature.begin(name, lesson)
  if session then feature.leave() end
  local list = recording.parse(shell.readText(recording.PATH))
  if #list.problems > 0 then return shell.alert("~/.config/omv/recording " .. list.problems[1], 4) end
  local workflow, problem = recording.resolve(list, name)
  if not workflow then return shell.alert(problem, 2) end
  local ok, recorder = pcall(require, RECORDERS[workflow.recorder])
  if not ok then return shell.alert("No " .. workflow.recorder .. " recorder", 2) end
  lesson = lesson and lesson ~= "" and lesson or os.date("%Y-%m-%d %H.%M")
  if recorder.configure then recorder.configure(list) end
  local stage = stageScreen(workflow)
  session = {
    workflow = workflow, lesson = lesson, list = list, recorder = recorder, take = 0, kept = 0, phase = "idle",
    folder = recording.folder(workflow, lesson, shell.HOME, os.time()), marks = {}, keys = {},
  }
  session.notesScreen = notesScreen(workflow, stage)
  if workflow.takes ~= "off" then
    mkdir(shell.STATE_DIR)
    writeFile(LAST_LESSON, session.folder .. "\n" .. workflow.name .. "\n")
  end
  local notesTemplate = workflow.notes
  if notesTemplate == nil and list.course.notes then notesTemplate = list.course.notes end
  if notesTemplate and notesTemplate ~= "presenter" and feature.notes then
    local notesPath = feature.notesFor(notesTemplate, workflow, lesson)
    if workflow.notes == "voice-script" then
      notesPath = hs.configdir .. "/voice-script-" .. voice.code(list.voice.languages[1]) .. ".md"
      if not hs.fs.attributes(notesPath) then notesPath = hs.configdir .. "/voice-script-en.md" end
    end
    local onPhone = workflow.notesOn == "phone"
    session.notesShown = feature.notes.show(notesPath,
      not onPhone and session.notesScreen or nil, workflow, not onPhone and session.notesScreen == stage)
    if onPhone then feature.startPhone(false) end
  end
  bindKeys(list)
  if workflow.fontSize then setGhosttyFont(workflow.fontSize) end
  if workflow.bar == "hidden" or workflow.bar == "dot" then hs.task.new(shell.SKETCHYBAR, nil, { "--bar", "hidden=on" }):start() end
  if workflow.notices then quiet.active = true end
  desk.playersIn("playing", function(playing)
    desk.shownApps(workflow.hideWorkspaces, workflow.hide, function(shown)
      if not session then return end
      local observed = { focusOn = desk.focusOn(), playing = workflow.music and playing or {}, shown = shown }
      session.desk = meeting.enter(observed)
      if not workflow.dnd then session.desk.focus = false end
      if session.desk.focus then desk.toggleFocus() end
      desk.tellPlayers(session.desk.paused, "pause")
      desk.setApps(session.desk.hidden, true)
    end)
  end)
  recorder.prepare(workflow, function(ready, reason)
    if not ready then shell.alert(reason or "The recorder isn't ready", 3) end
  end)
  showBar()
  emit("begin", { workflow = workflow.name, lesson = lesson, folder = session.folder })
  shell.alert(workflow.name .. " · " .. lesson .. " · " .. recording.keyLabel(list.keys.keep) .. " records", 2)
end

-- Turns the workflow off: stops a take (and keeps it), puts the desk back, and runs the after
-- steps on the lesson's kept takes.
function feature.leave()
  if not session then return end
  local ending = session
  stopTake(function(file)
    if file then ending.kept = ending.kept + 1 end
    unbindKeys()
    if ending.notesShown and feature.notes then feature.notes.hide() end
    if ending.phone and phone then phone.stop() end
    if ending.workflow.fontSize then setGhosttyFont(nil) end
    if ending.workflow.bar == "hidden" or ending.workflow.bar == "dot" then hs.task.new(shell.SKETCHYBAR, nil, { "--bar", "hidden=off" }):start() end
    if ending.workflow.notices then quiet.active = false end
    ending.recorder.leave()
    if ending.desk then
      local enteredDesk = ending.desk
      desk.playersIn("paused", function(paused)
        local left = meeting.leave(enteredDesk, { focusOn = desk.focusOn(), paused = paused })
        if left.focus then desk.toggleFocus() end
        desk.tellPlayers(left.resume, "play")
        desk.setApps(left.unhide, false)
      end)
    end
    session = nil
    showBar()
    emit("leave", { workflow = ending.workflow.name, lesson = ending.lesson, folder = ending.folder, kept = ending.kept })
    local steps = ending.workflow.after or {}
    local hasTakes = ending.workflow.takes ~= "off" and #recording.keptTakes(listFolder(ending.folder)) > 0
    if hasTakes and ending.workflow.review and ending.workflow.takes == "files" then
      shell.alert("Recording off", 0.8)
      hs.timer.doAfter(0.4, function() feature.review(ending.folder, ending.workflow, ending.list) end)
    elseif hasTakes and #steps > 0 then
      feature.after(ending.folder, ending.workflow, ending.list)
      shell.alert("Recording off · " .. table.concat(steps, ", ") .. " running", 1.6)
    else
      shell.alert("Recording off", 1.2)
    end
  end)
end

-- The take review: each kept take with its length and first words; Space plays one in Quick
-- Look, Backspace scraps it, and Done runs the after steps on what's left.
local reviewed = {}
local quickLook = nil

local function playTake(file)
  if quickLook and quickLook:isRunning() then quickLook:terminate() end
  quickLook = hs.task.new("/usr/bin/qlmanage", function()
    quickLook = nil
  end, { "-p", file })
  quickLook:start()
end

-- Each take's length and first words, once, one take after another, in the background;
-- changed is called when they're all known.
local learning = {}
local function learnTakes(folder, takes, language, changed)
  if learning[folder] then return end
  local queue = {}
  for _, name in ipairs(takes) do
    if not reviewed[folder .. "/" .. name] then queue[#queue + 1] = name end
  end
  local function nextTake()
    local name = table.remove(queue, 1)
    if not name then
      learning[folder] = nil
      return changed()
    end
    local file = folder .. "/" .. name
    local wav = os.tmpname() .. ".wav"
    shell.execute("/opt/homebrew/bin/ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 " .. quote(file)
      .. "; /opt/homebrew/bin/ffmpeg -nostdin -v error -y -t 25 -i " .. quote(file) .. " -vn -ac 1 -ar 16000 " .. quote(wav)
      .. " && " .. quote(DICTATE) .. " file " .. quote(wav) .. " " .. quote(language) .. " | head -3; rm -f " .. quote(wav), function(output)
      local seen = { length = tonumber((output or ""):match("^%s*([%d%.]+)")), first = "" }
      for line in (output or ""):gmatch("[^\n]+") do
        local text = line:match("^segment\t[%d%.]+\t[%d%.]+\t(.*)$")
        if text and seen.first == "" then seen.first = text end
      end
      reviewed[file] = seen
      nextTake()
    end)
  end
  if #queue == 0 then return end
  learning[folder] = true
  nextTake()
end

local REVIEW_FOOTER = { { key = "Space", text = "play" }, { key = "⌫", text = "scrap" }, { key = "Enter", text = "on Done, join" }, { key = "Esc", text = "later" } }

function feature.review(folder, workflow, list, selected)
  local takes = recording.keptTakes(listFolder(folder))
  if #takes == 0 then return shell.alert("No kept takes in " .. folder:match("[^/]+$"), 1.4) end
  local lengths, first = {}, {}
  for _, name in ipairs(takes) do
    local seen = reviewed[folder .. "/" .. name]
    if seen then lengths[name], first[name] = seen.length, seen.first end
  end
  local steps = workflow.after or {}
  local rows = { { id = "-done", icon = "󰄬", tone = "ok", label = "Done",
    hint = #steps > 0 and table.concat(steps, ", ") or "no after steps" } }
  for _, row in ipairs(recording.reviewRows(takes, lengths, first)) do rows[#rows + 1] = row end
  local screen = { prompt = "Takes of " .. folder:match("[^/]+$") .. "…", rows = rows, space = true, clearable = true,
    footer = REVIEW_FOOTER, selected = selected }
  local frame = shell.centered(shell.LIST_WIDTH, shell.listHeight(#rows, shell.LIST_VISIBLE_ROWS) + 30)
  local function indexOf(id)
    for index, row in ipairs(rows) do if row.id == id then return index end end
    return 1
  end
  shell.show("recording-review", frame, card.html(screen), function(message)
    local id = message.id or ""
    if message.type == "close" then
      shell.close()
      return shell.alert("Takes kept · omv record review or join \"" .. folder:match("[^/]+$") .. "\" later", 2)
    end
    if id == "-done" and message.type == "choose" then
      shell.close()
      if #steps == 0 then return end
      feature.after(folder, workflow, list)
      return shell.alert(table.concat(steps, ", ") .. " running", 1.4)
    end
    if id == "-done" or id == "" then return end
    if message.type == "space" or message.type == "choose" then return playTake(folder .. "/" .. id) end
    if message.type == "clear" then
      local file = folder .. "/" .. id
      local marks = file:gsub("%.%w+$", ".marks")
      mkdir(folder .. "/scrapped")
      os.rename(file, folder .. "/scrapped/" .. id)
      os.rename(marks, folder .. "/scrapped/" .. marks:match("[^/]+$"))
      emit("take-scrapped", { file = file })
      return feature.review(folder, workflow, list, math.max(1, indexOf(id) - 1))
    end
  end)
  learnTakes(folder, takes, (list.voice.languages[1] or "en-US"), function()
    if shell.isOpen("recording-review") then feature.review(folder, workflow, list, selected) end
  end)
end

-- omv record review: the last lesson's takes.
function feature.reviewLast()
  local text = shell.readText(LAST_LESSON) or ""
  local folder, name = text:match("^([^\n]+)\n?([^\n]*)")
  if not folder then return shell.alert("Record a lesson first", 1.4) end
  local list = recording.parse(shell.readText(recording.PATH))
  local workflow = recording.resolve(list, name ~= "" and name or "lecture") or recording.resolve(list, "lecture")
  feature.review(folder, workflow, list)
end

-- Runs the after steps on a lesson folder in the background, at low priority.
function feature.after(folder, workflow, list)
  local steps = table.concat(workflow.after or {}, ",")
  local environment = {
    OMV_LESSON = folder, OMV_STEPS = steps, OMV_RUN = expand(workflow.run or ""), OMV_OPEN_IN = workflow.openIn or "",
    OMV_LANGUAGE = (list and list.voice.languages[1]) or "en-US", HOME = shell.HOME,
    OMV_VOICE_ENGINE = list and list.voice.engine or "chatterbox", OMV_VOICE_LANGUAGE = (list and list.voice.languages[1]) or "en-US",
    OMV_THUMBNAIL_AT = workflow.thumbnailAt and tostring(workflow.thumbnailAt) or "",
    OMV_DESCRIPTION_FOR = list and list.course.descriptionFor or "youtube", OMV_COURSE = list and list.course.name or "",
    OMV_DESCRIBE_WITH = list and list.course.describeWith and expand(list.course.describeWith) or "",
    OMV_VOICE_ID = list and list.voice.voiceId or "", OMV_VOICE_REFERENCE = list and list.voice.reference or "", PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
  }
  local task = hs.task.new("/usr/bin/nice", function(code, output, errors)
    local message = code == 0 and ((output or ""):match("([^\n]+)\n?$") or "Done") or ((errors or ""):match("([^\n]+)\n?$") or "After steps failed")
    shell.alert(message, 2.5)
    emit("after-done", { folder = folder, ok = code == 0, message = message })
  end, { "-n", "10", AFTER, folder })
  task:setEnvironment(environment)
  task:start()
end

function feature.isOn()
  return session ~= nil
end

-- omv record …, hs -c, the bar and the hammerspoon:// link all come here.
function feature.command(words)
  local list = recording.parse(shell.readText(recording.PATH))
  local parsed, problem = recording.command(words or {}, recording.names(list))
  if not parsed then return shell.alert(problem, 1.6) end
  if parsed.action == "begin" then return feature.begin(parsed.workflow, parsed.lesson) end
  if parsed.action == "setup" then return feature.setup(list) end
  if parsed.action == "fix" then return feature.fixLine() end
  if parsed.action == "voice-train" then return feature.train() end
  if parsed.action == "continue" then return feature.continue() end
  if parsed.action == "course" then return feature.course() end
  if parsed.action == "review" then return feature.reviewLast() end
  if parsed.action == "phone" then
    if not (session and session.phone) then return shell.alert("Turn on a workflow with notes on = phone first", 1.8) end
    return feature.startPhone(parsed.fresh)
  end
  if parsed.action == "toggle" then
    if session then return run("keep") end
    return feature.open()
  end
  if parsed.action == "start" then
    if session then return run("keep") end
    return shell.alert("Pick a workflow first: omv record code \"03 Caching\"", 2)
  end
  if not session then return shell.alert("No recording workflow is on", 1.2) end
  run(parsed.action, parsed.scene)
end

local function voiceEnvironment(list)
  return {
    HOME = shell.HOME, PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin",
    OMV_VOICE_ENGINE = list.voice.engine, OMV_VOICE_LANGUAGE = list.voice.languages[1] or "en-US",
    OMV_VOICE_ID = list.voice.voiceId or "", OMV_VOICE_REFERENCE = list.voice.reference or "",
  }
end

-- Says text in place of segment in take, through clone-voice.sh fix.
local function applyFix(list, take, segment, text)
  local textFile = os.tmpname()
  writeFile(textFile, text .. "\n")
  shell.alert("Saying it in your voice…", 1.5)
  local task = hs.task.new(CLONE, function(code, output, errors)
    os.remove(textFile)
    local said = code == 0 and output or errors
    shell.alert((said or ""):match("([^\n]+)\n?$") or (code == 0 and "Fixed" or "Couldn't fix it"), 3)
  end, { "fix", take, string.format("%.3f", segment.start), string.format("%.3f", segment.finish), textFile })
  task:setEnvironment(voiceEnvironment(list))
  task:start()
end

local function pickSegment(list, take, segments)
  local rows = voice.rows(segments, recording.clock)
  if #rows == 0 then return shell.alert("Nothing heard in " .. take:match("[^/]+$"), 1.6) end
  local screen = { prompt = "Fix which line? " .. take:match("[^/]+$"), rows = rows }
  shell.show("recording-fix", shell.centered(shell.LIST_WIDTH, shell.listHeight(#rows, shell.LIST_VISIBLE_ROWS)), card.html(screen), function(message)
    if message.type ~= "choose" then return shell.close() end
    local segment = segments[tonumber(message.id)]
    shell.close()
    hs.timer.doAfter(0.2, function()
      local input = { prompt = "Say instead…", rows = {}, input = true, query = segment.text,
        hint = recording.clock(segment.start) .. " · type what it should say · Enter says it in your voice" }
      shell.show("recording-fix-text", shell.centered(shell.LIST_WIDTH, 28 + 46 + 44 + 4), card.html(input), function(reply)
        if reply.type == "close" then return shell.close() end
        if reply.type ~= "submit" then return end
        shell.close()
        if (reply.id or ""):match("%S") then applyFix(list, take, segment, reply.id) end
      end)
    end)
  end)
end

-- Transcribes take with timestamps, then lists what it says to pick a line to fix.
local function transcribeTake(list, take)
  shell.alert("Listening to " .. take:match("[^/]+$") .. "…", 1.5)
  local wav = os.tmpname() .. ".wav"
  local language = list.voice.languages[1] or "en-US"
  shell.execute("/opt/homebrew/bin/ffmpeg -nostdin -v error -y -i " .. quote(take) .. " -vn -ac 1 -ar 16000 " .. quote(wav)
    .. " && " .. quote(DICTATE) .. " file " .. quote(wav) .. " " .. quote(language) .. "; rm -f " .. quote(wav), function(output)
    local segments = {}
    for line in output:gmatch("[^\n]+") do
      local start, finish, text = line:match("^segment\t([%d%.]+)\t([%d%.]+)\t(.*)$")
      if start then segments[#segments + 1] = { start = tonumber(start), finish = tonumber(finish), text = text } end
    end
    pickSegment(list, take, segments)
  end)
end

-- Fix a line: the last lesson's takes, newest first, then what one says.
function feature.fixLine()
  local list = recording.parse(shell.readText(recording.PATH))
  local folder = session and session.folder or (shell.readText(LAST_LESSON) or ""):match("[^\n]+")
  if not folder then return shell.alert("Record a lesson first", 1.4) end
  local takes = recording.keptTakes(listFolder(folder))
  if #takes == 0 then return shell.alert("No kept takes in " .. folder:match("[^/]+$"), 1.4) end
  local rows = {}
  for index = #takes, 1, -1 do rows[#rows + 1] = { id = takes[index], icon = "󰎈", label = takes[index], hint = folder:match("[^/]+$") } end
  local screen = { prompt = "Fix a line in…", rows = rows }
  shell.show("recording-takes", shell.centered(shell.MENU_WIDTH + 120, shell.menuHeight(screen)), card.html(screen), function(message)
    if message.type ~= "choose" then return shell.close() end
    shell.close()
    transcribeTake(list, folder .. "/" .. message.id)
  end)
end

-- omv record voice-train: your voice from the samples read with the voice-sample workflow.
function feature.train()
  local list = recording.parse(shell.readText(recording.PATH))
  shell.alert("Making your " .. list.voice.engine .. " voice…", 1.5)
  local task = hs.task.new(CLONE, function(code, output, errors)
    shell.alert(((code == 0 and output or errors) or ""):match("([^\n]+)\n?$") or "Done", 3)
  end, { "train" })
  task:setEnvironment(voiceEnvironment(list))
  task:start()
end

-- omv record setup: OBS's collection, profile and scenes, with the lecture workflow's stage.
function feature.setup(list)
  local obs = require("features.recorders.obs")
  local workflow = recording.resolve(list, "lecture") or recording.DEFAULTS
  shell.alert("Setting OBS up…", 1.5)
  obs.setup(list, stageScreen(workflow), workflow.aspect, function(ok, problem)
    shell.alert(ok and "OBS is set up: scenes Screen, Screen + camera, Slides + camera and Camera" or ("OBS setup: " .. tostring(problem)), 4)
  end)
end

-- The card: workflows to pick, then the lesson's name.
local function askLesson(name)
  local screen = { prompt = "Lesson…", rows = {}, input = true, hint = name .. " · the lesson's name, used for its folder · Enter to start" }
  shell.show("recording-lesson", shell.centered(shell.MENU_WIDTH + 200, 28 + 46 + 44 + 4), card.html(screen), function(message)
    if message.type == "close" then return shell.close() end
    if message.type ~= "submit" then return end
    shell.close()
    hs.timer.doAfter(0.2, function() feature.begin(name, message.id) end)
  end)
end

-- The settings of one workflow, stepped with Left and Right, each change saved at once.
local editWorkflows
local function editWorkflow(name, selected)
  local list = recording.parse(shell.readText(recording.PATH))
  if #list.problems > 0 then return shell.alert("~/.config/omv/recording " .. list.problems[1], 4) end
  local workflow = recording.resolve(list, name)
  if not workflow then return editWorkflows() end
  local rows = recording.editRows(workflow)
  local back = function() editWorkflows(name) end
  local frame = shell.centered(shell.LIST_WIDTH, shell.listHeight(#rows, #rows) + 30)
  shell.show("recording-edit", frame, card.html({ prompt = "Workflow " .. name .. "…", rows = rows, compact = true, step = true, selected = selected,
    footer = "← → change · saved at once · " .. recording.keyLabel(list.keys.keep) .. " records" }), function(message)
    local id = message.id or ""
    local direction, key = id:match("^(%-?1):(.+)$")
    if message.type == "choose" then direction, key = "1", id end
    if not key then return back() end
    local screens = { "laptop", "main", "screen 2", "screen 3" }
    local value = recording.stepValue(key, workflow[recording.fieldOf(key)], tonumber(direction), screens)
    if value == nil then return end
    local text = recording.setSetting(shell.readText(recording.PATH) or recording.TEMPLATE, name, key, value)
    if not writeFile(recording.PATH, text) then return shell.alert("Couldn't save ~/.config/omv/recording", 2) end
    for index, row in ipairs(rows) do
      if row.id == key then return editWorkflow(name, index) end
    end
  end, { onEscape = back })
end

-- The workflows to edit, and the file itself.
function editWorkflows(selectedName)
  local list = recording.parse(shell.readText(recording.PATH))
  local rows, selected = {}, nil
  for _, name in ipairs(recording.names(list)) do
    local workflow = recording.resolve(list, name)
    if workflow then
      rows[#rows + 1] = { id = name, icon = "󰒓", label = name, hint = workflow.recorder .. " · " .. workflow.aspect .. " · " .. workflow.takes }
      if name == selectedName then selected = #rows end
    end
  end
  rows[#rows + 1] = { id = "-file", icon = "󰈙", label = "Open the file…", hint = "~/.config/omv/recording" }
  local screen = { prompt = "Edit which workflow?", rows = rows, selected = selected }
  shell.show("recording-edit", shell.centered(shell.MENU_WIDTH + 120, shell.menuHeight(screen)), card.html(screen), function(message)
    if message.type ~= "choose" then return shell.close() end
    if message.id == "-file" then
      shell.close()
      if not hs.fs.attributes(recording.PATH) then writeFile(recording.PATH, recording.TEMPLATE) end
      return hs.task.new("/usr/bin/open", nil, { "-t", recording.PATH }):start()
    end
    editWorkflow(message.id)
  end)
end

function feature.open()
  if shell.isOpen("recording") then return shell.close() end
  local list = recording.parse(shell.readText(recording.PATH))
  local rows = {}
  if session then
    rows[#rows + 1] = { id = "-leave", icon = "󰙧", label = "Stop recording " .. session.workflow.name, hint = session.lesson }
  end
  local lessons = courseLessons(list)
  if not session and #lessons > 0 then
    local nextOne = recording.nextLesson(lessons, function(each) return recorded(list, each) end)
    if nextOne then
      rows[#rows + 1] = { id = "-next", icon = "󰐊", tone = "ok", label = "Next: " .. nextOne.name, hint = lessonWorkflow(list, nextOne) }
    end
    rows[#rows + 1] = { id = "-course", icon = "󰂺", label = "Lessons…", hint = (list.course.name or "the course") .. " · " .. #lessons }
  end
  for _, name in ipairs(recording.names(list)) do
    local workflow = recording.resolve(list, name)
    if workflow then
      rows[#rows + 1] = { id = name, icon = "󰻃", label = name, hint = workflow.recorder .. (workflow.takes ~= "off" and " · takes" or "") }
    end
  end
  if not session and shell.readText(LAST_LESSON) then
    rows[#rows + 1] = { id = "-review", icon = "󰎈", label = "Review the last takes…", hint = ((shell.readText(LAST_LESSON) or ""):match("([^/\n]+)\n") or "") }
  end
  rows[#rows + 1] = { id = "-settings", icon = "󰒓", label = "Edit workflows…", hint = "← → in each" }
  local screen = { prompt = "Record…", rows = rows }
  shell.show("recording", shell.centered(shell.MENU_WIDTH + 80, shell.menuHeight(screen)), card.html(screen), function(message)
    if message.type ~= "choose" then return shell.close() end
    shell.close()
    if message.id == "-leave" then return feature.leave() end
    if message.id == "-next" then return hs.timer.doAfter(0.2, feature.continue) end
    if message.id == "-course" then return hs.timer.doAfter(0.2, feature.course) end
    if message.id == "-review" then return hs.timer.doAfter(0.2, feature.reviewLast) end
    if message.id == "-settings" then return hs.timer.doAfter(0.2, function() editWorkflows() end) end
    hs.timer.doAfter(0.2, function() askLesson(message.id) end)
  end)
end

-- hammerspoon://omv-record?do=retake, for a Stream Deck, Raycast or Shortcuts.
hs.urlevent.bind("omv-record", function(_, params)
  local words = {}
  for word in tostring(params["do"] or ""):gmatch("%S+") do words[#words + 1] = word end
  feature.command(words)
end)

return feature
