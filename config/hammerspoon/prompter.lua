-- The phone prompter's pure parts: what the page is sent, which requests it may make, and what
-- a tap on the phone does. features/prompter.lua serves them; prompter.html is the page.

local recnotes = require("recnotes")

local prompter = {}

-- How many lines the page shows around the current one.
prompter.BEFORE = 1
prompter.AFTER = 6

-- The address to open on the phone.
function prompter.url(address, port, token)
  return "http://" .. address .. ":" .. port .. "/" .. token
end

-- The first IPv4 address that isn't the Mac's own loopback or a link-local one, from a list.
function prompter.lanAddress(addresses)
  for _, address in ipairs(addresses or {}) do
    if address:match("^%d+%.%d+%.%d+%.%d+$") and not address:match("^127%.") and not address:match("^169%.254%.") then
      return address
    end
  end
  return nil
end

-- What a request asks for: "page", "state" (with the version the page has), "tap" (with
-- its gesture) or nil for anything without the token, which gets a 404.
function prompter.route(path, token)
  local own, rest = tostring(path or ""):match("^/([^/?]+)(.*)$")
  if not own or own ~= token then return nil end
  if rest == "" or rest == "/" then return { kind = "page" } end
  -- Each value is in the path, since a query may not reach the server.
  local version = rest:match("^/state/(%d+)$")
  if version or rest == "/state" then return { kind = "state", version = tonumber(version or "0") } end
  local gesture = rest:match("^/tap/([%w%-]+)$")
  if gesture then return { kind = "tap", gesture = gesture } end
  return nil
end

-- What a gesture does with phone taps set to taps: an action's name, or nil.
function prompter.tapAction(taps, gesture)
  if taps == "keep" then
    if gesture == "tap" then return "keep" end
    if gesture == "swipe-down" then return "retake" end
  elseif taps == "next" then
    if gesture == "tap" then return "next" end
    if gesture == "swipe-down" then return "previous" end
  end
  return nil
end

-- The page's state: the lines around the current step, the place, and the take. status is
-- { phase, take, kept, countdown }.
function prompter.state(steps, index, settings, status, version)
  local lines = {}
  local first = math.max(1, index - prompter.BEFORE)
  for at = first, math.min(#steps, index + prompter.AFTER) do
    lines[#lines + 1] = { text = steps[at].text, heading = steps[at].heading and true or false, current = at == index }
  end
  status = status or {}
  return {
    version = version or 0,
    lines = lines,
    index = index,
    count = #steps,
    heading = recnotes.headingAt(steps, index),
    size = settings.size,
    mirror = settings.mirror and true or false,
    at = settings.at,
    taps = settings.taps ~= "off",
    phase = status.phase or "off",
    take = status.take or 0,
    kept = status.kept or 0,
    countdown = status.countdown,
    warning = status.warning,
    problem = status.problem,
    level = status.level,
    keys = status.keys,
  }
end

return prompter
