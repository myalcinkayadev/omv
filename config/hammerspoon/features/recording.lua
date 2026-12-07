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

local function showBar()
  local text = recording.barText(session and {
    workflow = session.workflow.name, phase = session.phase, take = session.take, kept = session.kept,
  } or nil)
  hs.task.new(shell.SKETCHYBAR, nil, {
    "--set", "take", "drawing=" .. (text and "on" or "off"), "label=" .. (text or ""),
    "icon.color=" .. ((session and session.phase == "recording") and "0xffff5555" or "0xffffffff"),
  }):start()
end

-- The screen the workflow records, among the screens plugged in, or the main one.
local function stageScreen(workflow)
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
  local style = { textSize = 96, radius = 24, fadeInDuration = 0, fadeOutDuration = 0.1 }
  hs.alert.show(tostring(left), style, screen, 0.9)
  countdownTimer = hs.timer.doEvery(1, function()
    left = left - 1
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
    session.phase = "idle"
    showBar()
    return done(nil)
  end
  if session.phase ~= "recording" then return done(nil) end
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
    return shell.alert("Retake marked", 0.8)
  end
  if session.phase ~= "recording" and session.phase ~= "countdown" then return startTake() end
  stopTake(function(file)
    if not session then return end
    if file then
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
    writeFile(LAST_LESSON, session.folder .. "\n")
  end
  if workflow.notes and workflow.notes ~= "presenter" and feature.notes then
    local notesPath = expand(recording.folder({ folder = workflow.notes, name = workflow.name }, lesson, shell.HOME, os.time()))
    if workflow.notes == "voice-script" then
      notesPath = hs.configdir .. "/voice-script-" .. voice.code(list.voice.languages[1]) .. ".md"
      if not hs.fs.attributes(notesPath) then notesPath = hs.configdir .. "/voice-script-en.md" end
    end
    session.notesShown = feature.notes.show(notesPath,
      session.notesScreen, workflow, session.notesScreen == stage)
  end
  bindKeys(list)
  if workflow.fontSize then setGhosttyFont(workflow.fontSize) end
  if workflow.bar == "hidden" then hs.task.new(shell.SKETCHYBAR, nil, { "--bar", "hidden=on" }):start() end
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
    if ending.workflow.fontSize then setGhosttyFont(nil) end
    if ending.workflow.bar == "hidden" then hs.task.new(shell.SKETCHYBAR, nil, { "--bar", "hidden=off" }):start() end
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
    local steps = ending.workflow.after or {}
    if ending.workflow.takes ~= "off" and #steps > 0 and #recording.keptTakes(listFolder(ending.folder)) > 0 then
      feature.after(ending.folder, ending.workflow, ending.list)
      shell.alert("Recording off · " .. table.concat(steps, ", ") .. " running", 1.6)
    else
      shell.alert("Recording off", 1.2)
    end
  end)
end

-- Runs the after steps on a lesson folder in the background, at low priority.
function feature.after(folder, workflow, list)
  local steps = table.concat(workflow.after or {}, ",")
  local environment = {
    OMV_LESSON = folder, OMV_STEPS = steps, OMV_RUN = expand(workflow.run or ""), OMV_OPEN_IN = workflow.openIn or "",
    OMV_LANGUAGE = (list and list.voice.languages[1]) or "en-US", HOME = shell.HOME,
    OMV_VOICE_ENGINE = list and list.voice.engine or "chatterbox", OMV_VOICE_LANGUAGE = (list and list.voice.languages[1]) or "en-US",
    OMV_VOICE_ID = list and list.voice.voiceId or "", OMV_VOICE_REFERENCE = list and list.voice.reference or "", PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
  }
  local task = hs.task.new("/usr/bin/nice", function(code, output, errors)
    local message = code == 0 and ((output or ""):match("([^\n]+)\n?$") or "Done") or ((errors or ""):match("([^\n]+)\n?$") or "After steps failed")
    shell.alert(message, 2.5)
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
  obs.setup(list, stageScreen(workflow), function(ok, problem)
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

function feature.open()
  if shell.isOpen("recording") then return shell.close() end
  local list = recording.parse(shell.readText(recording.PATH))
  local rows = {}
  if session then
    rows[#rows + 1] = { id = "-leave", icon = "󰙧", label = "Stop recording " .. session.workflow.name, hint = session.lesson }
  end
  for _, name in ipairs(recording.names(list)) do
    local workflow = recording.resolve(list, name)
    if workflow then
      rows[#rows + 1] = { id = name, icon = "󰻃", label = name, hint = workflow.recorder .. (workflow.takes ~= "off" and " · takes" or "") }
    end
  end
  rows[#rows + 1] = { id = "-settings", icon = "󰒓", label = "Edit workflows…", hint = "~/.config/omv/recording" }
  local screen = { prompt = "Record…", rows = rows }
  shell.show("recording", shell.centered(shell.MENU_WIDTH + 80, shell.menuHeight(screen)), card.html(screen), function(message)
    if message.type ~= "choose" then return shell.close() end
    shell.close()
    if message.id == "-leave" then return feature.leave() end
    if message.id == "-settings" then
      if not hs.fs.attributes(recording.PATH) then writeFile(recording.PATH, recording.TEMPLATE) end
      return hs.task.new("/usr/bin/open", nil, { "-t", recording.PATH }):start()
    end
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
