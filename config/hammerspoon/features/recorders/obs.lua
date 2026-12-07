-- The obs recorder: drives OBS Studio over its WebSocket server (obs-websocket 5, built into
-- OBS 28 and later). When OBS isn't running, omv opens it with omv's scene collection and
-- profile and a WebSocket password of its own, kept in ~/.local/state/omv/obs-password, so
-- nothing in OBS's settings has to be copied by hand. A take is OBS's recording, renamed to
-- take-NN when it stops; marks become OBS chapters too where the output takes them (Hybrid MP4).
-- obsws.lua holds the protocol; omv record setup makes the scenes.

local obsws = require("obsws")
local recording = require("recording")

-- hearsMic: OBS's meter says when the mic hears you, kept in lastVoice, for the silence check.
local recorder = { name = "obs", extension = "mp4", hearsMic = true, lastVoice = nil }

-- A peak above this, about -30 dB, is a voice rather than the room.
local VOICE_PEAK = 0.03

local BUNDLE = "com.obsproject.obs-studio"
local PASSWORD_FILE = os.getenv("HOME") .. "/.local/state/omv/obs-password"
local CONNECT_SECONDS = 25

local settings = { port = 4455, collection = "omv", profile = "omv", canvas = "1920x1080", fps = 30 }
local workflow = {}
local socket = nil
local identified = false
local waiting = {}
local pending = {}
local nextId = 0
local launched = false
local recordingNow = false
local stopping = nil

local function readText(path)
  local file = io.open(path, "r")
  if not file then return nil end
  local text = file:read("*a")
  file:close()
  return text
end

local function storedPassword()
  local text = readText(PASSWORD_FILE)
  return text and text:match("%S+") or nil
end

local function newPassword()
  local bytes = hs.hash.bSHA256(tostring(hs.timer.absoluteTime()) .. tostring(math.random()) .. os.time())
  local password = obsws.password(bytes)
  os.execute("/bin/mkdir -p '" .. os.getenv("HOME") .. "/.local/state/omv'")
  local file = io.open(PASSWORD_FILE, "w")
  if file then
    file:write(password .. "\n")
    file:close()
    os.execute("/bin/chmod 600 '" .. PASSWORD_FILE .. "'")
  end
  return password
end

local function password()
  return settings.password or storedPassword()
end

local function settle(ok, problem)
  local callbacks = waiting
  waiting = {}
  for _, callback in ipairs(callbacks) do callback(ok, problem) end
end

local function send(message)
  if socket then socket:send(hs.json.encode(message)) end
end

-- Sends a request; done gets the response read by obsws.read.
local function request(kind, data, done)
  nextId = nextId + 1
  pending[tostring(nextId)] = done or function() end
  send(obsws.request(kind, nextId, data))
end

local function onEvent(read)
  if read.event == "InputVolumeMeters" then
    for _, input in ipairs(read.data.inputs or {}) do
      if input.inputName == "Mic" then
        local peak = 0
        for _, channel in ipairs(input.inputLevelsMul or {}) do
          peak = math.max(peak, channel[2] or 0)
        end
        -- The meter's level, in dB, and when it was heard.
        recorder.level, recorder.levelAt = recording.decibels(peak), hs.timer.secondsSinceEpoch()
        if peak > VOICE_PEAK then recorder.lastVoice = recorder.levelAt end
      end
    end
    return
  end
  if read.event == "RecordStateChanged" then
    local state = read.data.outputState
    if state == "OBS_WEBSOCKET_OUTPUT_STARTED" then recordingNow = true end
    if state == "OBS_WEBSOCKET_OUTPUT_STOPPED" then
      recordingNow = false
      if stopping then
        local finish = stopping
        stopping = nil
        finish(read.data.outputPath)
      end
    end
  end
end

local function onMessage(text)
  local ok, message = pcall(hs.json.decode, text)
  if not ok then return end
  local read = obsws.read(message)
  if read.kind == "hello" then
    local identify, problem = obsws.identify(read.hello, password(), hs.hash.bSHA256, hs.base64.encode)
    if not identify then return settle(false, problem .. "; set it in [obs] password, or quit OBS so omv opens it") end
    send(identify)
  elseif read.kind == "identified" then
    identified = true
    settle(true)
  elseif read.kind == "response" then
    local done = pending[read.id]
    pending[read.id] = nil
    if done then done(read) end
  elseif read.kind == "event" then
    onEvent(read)
  end
end

local function open()
  socket = hs.websocket.new("ws://127.0.0.1:" .. settings.port, function(kind, message)
    if kind == "received" then onMessage(message)
    elseif kind == "closed" or kind == "fail" then
      local wasIdentified = identified
      socket, identified = nil, false
      for id, done in pairs(pending) do
        pending[id] = nil
        done({ ok = false, problem = "OBS closed the connection", data = {} })
      end
      if not wasIdentified and #waiting > 0 and kind == "closed" then
        settle(false, "OBS refused the WebSocket password; set it in [obs] password, or quit OBS so omv opens it")
      end
    end
  end)
end

-- Opens OBS with omv's collection, profile and a password of its own.
local function launch()
  launched = true
  local secret = settings.password or newPassword()
  hs.task.new("/usr/bin/open", nil, { "-b", BUNDLE, "--args", "--collection", settings.collection, "--profile", settings.profile,
    "--websocket_port", tostring(settings.port), "--websocket_password", secret, "--disable-shutdown-check" }):start()
end

-- Connects, opening OBS first when it isn't running; done(ok, problem).
local function connect(done)
  if identified then return done(true) end
  waiting[#waiting + 1] = done
  if #waiting > 1 then return end
  if not hs.application.get(BUNDLE) then
    if not hs.application.pathForBundleID or not hs.application.pathForBundleID(BUNDLE) then
      return settle(false, "OBS isn't installed; omv record setup installs it")
    end
    launch()
  end
  local tries = 0
  local timer
  timer = hs.timer.doEvery(1, function()
    if identified or #waiting == 0 then return timer:stop() end
    tries = tries + 1
    if tries > CONNECT_SECONDS then
      timer:stop()
      return settle(false, "OBS didn't answer on port " .. settings.port .. "; turn on Tools > WebSocket Server Settings")
    end
    if not socket then open() end
  end)
end

-- Runs fn as a coroutine where call(kind, data) waits for OBS's answer.
local function flow(fn, done)
  local co
  local function call(kind, data)
    request(kind, data, function(read) assert(coroutine.resume(co, read)) end)
    return coroutine.yield()
  end
  co = coroutine.create(function()
    local ok, problem = pcall(fn, call)
    if done then done(ok and problem ~= false, not ok and problem or nil) end
  end)
  connect(function(ready, problem)
    if not ready then return done and done(false, problem) end
    assert(coroutine.resume(co))
  end)
end

function recorder.configure(list)
  for key, value in pairs(list.obs or {}) do settings[key] = value end
end

function recorder.prepare(chosen, done)
  workflow = chosen or {}
  flow(function(call)
    if workflow.scene then
      local read = call("SetCurrentProgramScene", { sceneName = workflow.scene })
      if not read.ok then error("OBS has no scene " .. workflow.scene .. "; omv record setup makes omv's scenes", 0) end
    end
  end, done)
end

function recorder.start(path, _, done)
  local folder = path:match("^(.*)/[^/]+$")
  flow(function(call)
    if folder then call("SetRecordDirectory", { recordDirectory = folder }) end
    local read = call("StartRecord")
    if not read.ok then error(read.problem or "OBS didn't start recording", 0) end
    recorder.path = path
    recordingNow = true
  end, done)
end

-- Stops OBS's recording and renames its file to the take's name, keeping OBS's extension.
function recorder.stop(done)
  if not recordingNow then return done(nil) end
  local target = recorder.path
  local finished = false
  local function finish(output)
    if finished then return end
    finished = true
    if output and target then
      local extension = output:match("%.(%w+)$") or recorder.extension
      local renamed = target:gsub("%.%w+$", "") .. "." .. extension
      if os.rename(output, renamed) then return done(renamed) end
    end
    done(output)
  end
  stopping = finish
  request("StopRecord", nil, function(read)
    if not read.ok then
      stopping = nil
      return finish(nil)
    end
    -- The event says the file is finished; the response's path is kept for when it's late.
    hs.timer.doAfter(8, function() if not finished then stopping = nil; finish(read.data.outputPath) end end)
  end)
end

function recorder.isRecording() return recordingNow end

-- For the checks while recording: done({ skipped, total, freeBytes }), or done() when OBS
-- doesn't answer.
function recorder.stats(done)
  if not identified then return done() end
  request("GetStats", nil, function(read)
    if not read.ok then return done() end
    local data = read.data
    done({
      skipped = (data.outputSkippedFrames or 0) + (data.renderSkippedFrames or 0),
      total = (data.outputTotalFrames or 0) + (data.renderTotalFrames or 0),
      freeBytes = data.availableDiskSpace and data.availableDiskSpace * 1024 * 1024 or nil,
    })
  end)
end

function recorder.scene(name)
  if not identified then return true end
  request("SetCurrentProgramScene", { sceneName = name }, function(read)
    if not read.ok then hs.alert.show("OBS has no scene " .. name, 1.5) end
  end)
  return true
end

function recorder.mark(kind)
  if identified and recordingNow then request("CreateRecordChapter", { chapterName = kind == "retake" and "Retake" or "Mark" }) end
end

-- Leaving the workflow: OBS is quit when omv opened it.
function recorder.leave()
  if socket then socket:close() end
  socket, identified = nil, false
  if launched then
    launched = false
    local app = hs.application.get(BUNDLE)
    if app then hs.timer.doAfter(1, function() app:kill() end) end
  end
end

local function findIn(list, key, name)
  for _, entry in ipairs(list or {}) do
    if (type(entry) == "table" and entry[key] == name) or entry == name then return true end
  end
  return false
end

-- omv record setup: omv's scene collection and profile, the canvas, and the scenes Screen,
-- Screen + camera, Slides + camera and Camera with the stage's display, the camera and the mic.
-- stage is the hs.screen to record, aspect the workflow's: the Stage is cropped to it below the
-- menu bar and the notch. done(ok, problem).
function recorder.setup(list, stage, aspect, done)
  recorder.configure(list)
  flow(function(call)
    local collections = call("GetSceneCollectionList").data.sceneCollections
    if not findIn(collections, nil, settings.collection) then call("CreateSceneCollection", { sceneCollectionName = settings.collection })
    else call("SetCurrentSceneCollection", { sceneCollectionName = settings.collection }) end
    local profiles = call("GetProfileList").data.profiles
    if not findIn(profiles, nil, settings.profile) then call("CreateProfile", { profileName = settings.profile })
    else call("SetCurrentProfile", { profileName = settings.profile }) end
    local width, height = settings.canvas:match("^(%d+)x(%d+)$")
    width, height = tonumber(width), tonumber(height)
    call("SetVideoSettings", { baseWidth = width, baseHeight = height, outputWidth = width, outputHeight = height,
      fpsNumerator = settings.fps, fpsDenominator = 1 })
    local scenes = call("GetSceneList").data.scenes
    local inputs = call("GetInputList").data.inputs
    local function haveInput(name) return findIn(inputs, "inputName", name) end
    local stageSettings = { type = 0 }
    if stage and stage.getUUID then stageSettings.display_uuid = stage:getUUID() end
    local stageCrop = {}
    if stage then
      local full, area = stage:fullFrame(), stage:frame()
      local mode = stage:currentMode() or {}
      stageCrop = obsws.cropFor({ x = full.x, y = full.y, w = full.w, h = full.h },
        recording.fitFrame({ x = area.x, y = area.y, w = area.w, h = area.h }, aspect), mode.scale or 1)
    end
    for _, scene in ipairs(obsws.SCENES) do
      if not findIn(scenes, "sceneName", scene.name) then call("CreateScene", { sceneName = scene.name }) end
      local items = call("GetSceneItemList", { sceneName = scene.name }).data.sceneItems or {}
      for _, source in ipairs(scene.sources) do
        local inputName = source == "Camera (corner)" and "Camera" or source
        -- The Stage already there gets the crop again, for a new screen or aspect.
        if source == "Stage" and stage then
          for _, item in ipairs(items) do
            if item.sourceName == "Stage" then
              local transform = { boundsType = "OBS_BOUNDS_SCALE_INNER", boundsWidth = width, boundsHeight = height, positionX = 0, positionY = 0, alignment = 5 }
              for key, value in pairs(stageCrop) do transform[key] = value end
              call("SetSceneItemTransform", { sceneName = scene.name, sceneItemId = item.sceneItemId, sceneItemTransform = transform })
            end
          end
        end
        if not findIn(items, "sourceName", inputName) then
          local read
          if haveInput(inputName) then
            read = call("CreateSceneItem", { sceneName = scene.name, sourceName = inputName })
          else
            local kind, inputSettings = "screen_capture", stageSettings
            if inputName == "Camera" then kind, inputSettings = "av_capture_input_v2", {} end
            read = call("CreateInput", { sceneName = scene.name, inputName = inputName, inputKind = kind, inputSettings = inputSettings })
            if not read.ok and inputName == "Camera" then
              read = call("CreateInput", { sceneName = scene.name, inputName = inputName, inputKind = "av_capture_input", inputSettings = {} })
            end
            if read.ok then inputs[#inputs + 1] = { inputName = inputName } end
          end
          if read.ok and read.data.sceneItemId then
            local transform = source == "Camera (corner)" and obsws.cornerTransform(width, height)
              or { boundsType = "OBS_BOUNDS_SCALE_INNER", boundsWidth = width, boundsHeight = height, positionX = 0, positionY = 0, alignment = 5 }
            if source == "Stage" and stage then
              for key, value in pairs(stageCrop) do transform[key] = value end
            end
            call("SetSceneItemTransform", { sceneName = scene.name, sceneItemId = read.data.sceneItemId, sceneItemTransform = transform })
          end
        end
      end
    end
    if not haveInput("Mic") then
      call("CreateInput", { sceneName = obsws.SCENES[1].name, inputName = "Mic", inputKind = "coreaudio_input_capture", inputSettings = { device_id = "default" } })
      for index = 2, #obsws.SCENES do call("CreateSceneItem", { sceneName = obsws.SCENES[index].name, sourceName = "Mic" }) end
    end
    call("SetCurrentProgramScene", { sceneName = "Screen + camera" })
  end, done)
end

return recorder
