-- The phone prompter: while a recording workflow with notes on = phone is on, Hammerspoon
-- serves prompter.html on your network, and the phone's Safari shows the notes from it in big
-- text, the current line nearest the camera. The link carries a token of its own, made new each
-- time, and the server stops when the workflow does. A QR code of the link shows on the Mac
-- until the phone opens it, and the link is copied for Universal Clipboard. prompter.lua holds
-- the pure parts.

local prompter = require("prompter")
local obsws = require("obsws")

local feature = {}

local PAGE = hs.configdir .. "/prompter.html"
local QRENCODE = { "/opt/homebrew/bin/qrencode", "/usr/local/bin/qrencode" }
local LINK_SECONDS = 120
local TOKEN_FILE = os.getenv("HOME") .. "/.local/state/omv/prompter-token"

local server = nil
local token = nil
local settings = {}
local version = 0
local current = nil
local onTap = nil
local link = nil
local linkCanvas = nil
local linkTimer = nil
local page = nil

local function readText(path)
  local file = io.open(path, "r")
  if not file then return nil end
  local text = file:read("*a")
  file:close()
  return text
end

local function hideLink()
  if linkTimer then linkTimer:stop() end
  if linkCanvas then linkCanvas:delete() end
  linkTimer, linkCanvas = nil, nil
end

local NO_STORE = { ["Cache-Control"] = "no-store" }

local function answer(_, path)
  local route = prompter.route(path, token)
  if not route then return "Not found", 404, NO_STORE end
  if route.kind == "page" then
    return page or "prompter.html is missing", page and 200 or 500, { ["Content-Type"] = "text/html; charset=utf-8", ["Cache-Control"] = "no-store" }
  end
  if route.kind == "state" then
    -- The phone found the Mac: the link's QR code has done its job.
    if linkCanvas then hs.timer.doAfter(0, hideLink) end
    if not current or route.version == version then return "", 204, NO_STORE end
    return hs.json.encode(current), 200, { ["Content-Type"] = "application/json", ["Cache-Control"] = "no-store" }
  end
  if route.kind == "tap" then
    local action = prompter.tapAction(settings.taps, route.gesture)
    if action and onTap then hs.timer.doAfter(0, function() onTap(action) end) end
    return "", 204, NO_STORE
  end
  return "Not found", 404, NO_STORE
end

-- The link's token: kept, so the page saved to the phone's Home Screen opens next time too.
-- omv record phone new makes a new one.
local function storedToken(fresh)
  local text = not fresh and readText(TOKEN_FILE) or nil
  local found = text and text:match("^(%w+)")
  if found and #found >= 16 then return found, false end
  local made = obsws.password(hs.hash.bSHA256(tostring(hs.timer.absoluteTime()) .. tostring(math.random()) .. os.time()))
  os.execute("/bin/mkdir -p '" .. os.getenv("HOME") .. "/.local/state/omv'")
  local file = io.open(TOKEN_FILE, "w")
  if file then
    file:write(made .. "\n")
    file:close()
    os.execute("/bin/chmod 600 '" .. TOKEN_FILE .. "'")
  end
  return made, true
end

-- The Mac's name on the network, which stays when its address changes; its address without one.
local function address()
  local name = hs.execute("/usr/sbin/scutil --get LocalHostName 2>/dev/null")
  name = name and name:match("^([%w%-]+)")
  if name then return name .. ".local" end
  local interfaces = hs.network.primaryInterfaces()
  if interfaces then
    local found = prompter.lanAddress(hs.network.addresses(interfaces))
    if found then return found end
  end
  return (hs.host.localizedName() or "mac"):gsub("[^%w%-]", "-") .. ".local"
end

-- Starts serving the prompter: options { port, size, mirror, at, taps, onTap, fresh }. Gives
-- the link and whether it's new, or nil and a problem.
function feature.start(options)
  feature.stop()
  page = readText(PAGE)
  settings, onTap = options, options.onTap
  local isNew
  token, isNew = storedToken(options.fresh)
  version, current = 0, nil
  server = hs.httpserver.new(false, false)
  server:setPort(options.port)
  server:setCallback(answer)
  local ok, problem = pcall(function() server:start() end)
  if not ok or not server:getPort() then
    server = nil
    return nil, "the prompter couldn't use port " .. options.port .. ": " .. tostring(problem or "taken") .. "; set prompter port"
  end
  link = prompter.url(address(), options.port, token)
  return link, isNew
end

-- The notes and the take as they are now; the page picks them up on its next ask.
function feature.update(steps, index, status)
  if not server then return end
  version = version + 1
  current = prompter.state(steps or {}, index or 1, settings, status, version)
end

-- The link as a QR code on screen, until the phone opens it; the link is copied too.
function feature.showLink(screen)
  if not link then return end
  hideLink()
  hs.pasteboard.setContents(link)
  screen = screen or hs.screen.primaryScreen()
  local frame = screen:frame()
  local size = 300
  local box = { x = frame.x + math.floor((frame.w - size) / 2), y = frame.y + math.floor((frame.h - size - 90) / 2), w = size, h = size + 90 }
  local function draw(image)
    hideLink()
    linkCanvas = hs.canvas.new(box)
    linkCanvas:level(hs.canvas.windowLevels.overlay)
    local elements = { { type = "rectangle", action = "fill", fillColor = { white = 1 }, roundedRectRadii = { xRadius = 16, yRadius = 16 } } }
    if image then
      elements[#elements + 1] = { type = "image", image = image, frame = { x = 20, y = 16, w = size - 40, h = size - 40 }, imageScaling = "scaleProportionally" }
    end
    elements[#elements + 1] = { type = "text", text = (image and "Scan with the iPhone's camera" or "Open on the iPhone (copied):") .. "\n" .. link,
      frame = { x = 12, y = image and size - 16 or 40, w = size - 24, h = 90 }, textSize = 13, textColor = { white = 0.1 },
      textAlignment = "center" }
    linkCanvas:replaceElements(elements)
    linkCanvas:clickActivating(false)
    linkCanvas:canvasMouseEvents(true)
    linkCanvas:mouseCallback(function() hideLink() end)
    linkCanvas:show()
    linkTimer = hs.timer.doAfter(LINK_SECONDS, hideLink)
  end
  local qrencode = nil
  for _, path in ipairs(QRENCODE) do
    if hs.fs.attributes(path) then qrencode = path end
  end
  if not qrencode then return draw(nil) end
  local file = os.tmpname() .. ".png"
  hs.task.new(qrencode, function(code)
    local image = code == 0 and hs.image.imageFromPath(file) or nil
    os.remove(file)
    draw(image)
  end, { "-o", file, "-s", "10", "-m", "2", link }):start()
end

function feature.link() return link end

function feature.stop()
  hideLink()
  if server then server:stop() end
  server, token, current, link, onTap = nil, nil, nil, nil, nil
end

return feature
