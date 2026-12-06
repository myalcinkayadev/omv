-- Meeting mode: Do Not Disturb on, the music paused, agents' notices held back and the apps on
-- workspaces 5 and 6 hidden while a meeting runs; everything it changed comes back when the
-- meeting ends. It starts when you join a meeting, or when one with a call link starts, and
-- the key list and the palette can end it or start it by hand.

local shell = require("shell")
local meeting = require("meeting")
local desk = require("features.desk")
local quiet = require("quiet")

local feature = {}

local CHECK_SECONDS = 30
-- How long a manual start lasts when no meeting runs.
local MANUAL_SECONDS = 60 * 60

local calendarCard = nil
-- What entering changed, while meeting mode is on.
local record = nil
-- True while starting asks the players and AeroSpace, so the timer doesn't start it twice.
local starting = false
local endTimer = nil
-- Meetings that started meeting mode, or that you left early, so they don't start it again.
local handled = {}

function feature.isOn()
  return record ~= nil
end

function feature.stop()
  if not record then return end
  local entered = record
  record = nil
  quiet.active = false
  if endTimer then endTimer:stop() end
  endTimer = nil
  shell.alert("Meeting mode off", 1.2)
  desk.playersIn("paused", function(paused)
    local left = meeting.leave(entered, { focusOn = desk.focusOn(), paused = paused })
    if left.focus then desk.toggleFocus() end
    desk.tellPlayers(left.resume, "play")
    desk.setApps(left.unhide, false)
  end)
end

-- Starts meeting mode until finish, a time in seconds; an event marks its meeting handled.
local function start(finish, event)
  if event then handled[meeting.key(event)] = true end
  if record or starting then return end
  starting = true
  shell.alert("Meeting mode on", 1.2)
  desk.playersIn("playing", function(playing)
    desk.shownApps(meeting.HIDDEN_WORKSPACES, nil, function(shown)
      starting = false
      record = meeting.enter({ focusOn = desk.focusOn(), playing = playing, shown = shown })
      quiet.active = true
      if record.focus then desk.toggleFocus() end
      desk.tellPlayers(record.paused, "pause")
      desk.setApps(record.hidden, true)
      endTimer = hs.timer.doAfter(math.max(1, finish - os.time()), feature.stop)
    end)
  end)
end

local function events()
  return calendarCard and calendarCard.events() or {}
end

-- The calendar calls this after it opened a meeting's call link.
function feature.joined(link)
  local event = meeting.joined(events(), os.time(), link)
  if event then start(event.finish, event) end
end

-- From the key list and the palette: ends meeting mode, or starts it until the meeting
-- running now ends, or for an hour.
function feature.toggle()
  if starting then return end
  if record then return feature.stop() end
  local event = meeting.joined(events(), os.time(), nil)
  start(event and event.finish or os.time() + MANUAL_SECONDS, event)
end

local function check()
  local event = meeting.due(events(), os.time(), handled)
  if event then start(event.finish, event) end
end

function feature.setup(calendar)
  calendarCard = calendar
  -- Kept on the feature, so it isn't garbage-collected.
  feature.timer = hs.timer.doEvery(CHECK_SECONDS, check)
end

return feature
