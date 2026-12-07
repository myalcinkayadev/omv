-- The mac recorder: macOS's own screencapture, the stage's screen or its frame, with the mic.
-- Nothing to install and nothing running between takes. Stopping interrupts it, and
-- screencapture finishes the file before it exits.

local recorder = { name = "mac", extension = "mov" }

local SCREENCAPTURE = "/usr/sbin/screencapture"

local task = nil
local file = nil
local stopped = nil

-- screencapture's display number for screen: 1 is the main one.
local function displayNumber(screen)
  for index, each in ipairs(hs.screen.allScreens()) do
    if each == screen then return index end
  end
  return nil
end

function recorder.prepare(_, done) done(true) end

-- Starts recording into path (with its extension); ctx = { screen, frame, whole }. A frame
-- records only that part of the screen; whole records the screen.
function recorder.start(path, ctx, done)
  -- -g records the mic; a cloned voice narrates instead.
  local arguments = { "-v", "-k" }
  if ctx.mic ~= false then table.insert(arguments, 2, "-g") end
  if ctx.frame and not ctx.whole then
    local f = ctx.frame
    arguments[#arguments + 1] = string.format("-R%d,%d,%d,%d", f.x, f.y, f.w, f.h)
  elseif ctx.screen then
    local number = displayNumber(ctx.screen)
    if number then arguments[#arguments + 1] = "-D" .. number end
  end
  arguments[#arguments + 1] = path
  file = path
  task = hs.task.new(SCREENCAPTURE, function(code, _, errors)
    local finished = stopped
    task = nil
    stopped = nil
    -- Interrupted, it exits 2 with the file saved.
    if finished then return finished(file) end
    if code ~= 0 and code ~= 2 then hs.alert.show("Recording stopped: " .. (errors or ""):gsub("%s+$", ""), 2) end
  end, arguments)
  if not task:start() then
    task = nil
    return done(false, "couldn't start screencapture")
  end
  done(true)
end

function recorder.stop(done)
  if not task then return done(nil) end
  stopped = done
  task:interrupt()
end

function recorder.isRecording() return task ~= nil end
function recorder.scene() return false end
function recorder.mark() end
function recorder.leave() if task then task:interrupt() end end

return recorder
