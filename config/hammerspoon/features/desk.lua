-- The quiet desk, shared by meeting mode and recording: whether Do Not Disturb is on and its
-- switch, the players that play and pausing them, and hiding the apps of some workspaces or by
-- name. What to change, and what leaving undoes, is worked out in meeting.lua.

local shell = require("shell")
local focus = require("focus")
local meeting = require("meeting")

local desk = {}

local DB = shell.HOME .. "/Library/DoNotDisturb/DB"
local SHORTCUTS = "/usr/bin/shortcuts"
-- A player busy or starting takes seconds to answer, so each is asked in the background and
-- given this long.
local PLAYER_SECONDS = 3

local function readJson(path)
  local text = shell.readText(path)
  if not text then return nil end
  local ok, data = pcall(hs.json.decode, text)
  return ok and data or nil
end

function desk.focusOn()
  return focus.activeMode(readJson(DB .. "/Assertions.json")) ~= nil
end

-- Runs the user's "omv Do Not Disturb" shortcut, when there is one; without it the Focus is
-- left alone.
function desk.toggleFocus()
  hs.task.new(SHORTCUTS, function(_, list)
    if focus.hasShortcut(list) then hs.task.new(SHORTCUTS, nil, { "run", focus.SHORTCUT }):start() end
  end, { "list" }):start()
end

-- Hands done the player's state. Only a player that is running is asked, so none is ever
-- launched.
local function playerState(player, done)
  if not hs.application.get(player) then return done(nil) end
  shell.osascript('tell application "' .. player .. '" to return player state as string', "AppleScript", PLAYER_SECONDS, function(state)
    done(state and state:gsub("%s+$", "") or nil)
  end)
end

-- Hands done the players in state, asking one after the other.
function desk.playersIn(state, done, found, index)
  found, index = found or {}, index or 1
  local player = meeting.PLAYERS[index]
  if not player then return done(found) end
  playerState(player, function(answer)
    if answer == state then found[#found + 1] = player end
    desk.playersIn(state, done, found, index + 1)
  end)
end

function desk.tellPlayers(players, command)
  for _, player in ipairs(players) do
    shell.osascript('tell application "' .. player .. '" to ' .. command, "AppleScript", PLAYER_SECONDS, function() end)
  end
end

-- Hands done the apps on workspaces, and the apps named, that are running and not hidden, as
-- bundle ids.
function desk.shownApps(workspaces, names, done)
  local function add(shown, seen, app)
    if app and not app:isHidden() and app:bundleID() and not seen[app:bundleID()] then
      seen[app:bundleID()] = true
      shown[#shown + 1] = app:bundleID()
    end
  end
  local function named(shown, seen)
    for _, name in ipairs(names or {}) do add(shown, seen, hs.application.get(name)) end
    done(shown)
  end
  if not workspaces or #workspaces == 0 then return named({}, {}) end
  shell.execute(shell.AEROSPACE .. " list-windows --workspace " .. table.concat(workspaces, " ")
    .. " --format '%{app-bundle-id}'", function(output)
    local shown, seen = {}, {}
    for _, bundle in ipairs(meeting.apps(output)) do add(shown, seen, hs.application.get(bundle)) end
    named(shown, seen)
  end)
end

function desk.setApps(bundles, hidden)
  for _, bundle in ipairs(bundles) do
    local app = hs.application.get(bundle)
    if app then
      if hidden then app:hide() else app:unhide() end
    end
  end
end

return desk
