-- obs-websocket 5's messages, as recorders/obs.lua sends and reads them: the Identify that
-- answers OBS's Hello, with the password worked into it when OBS asks for one, requests with
-- their ids, and what a response or event says. The hashing is handed in, so the Lua tests can
-- run it with luajit, without Hammerspoon.

local obsws = {}

obsws.RPC_VERSION = 1
-- Outputs (64): RecordStateChanged. Scenes (4): CurrentProgramSceneChanged. InputVolumeMeters
-- (65536), several times a second, for the check that the mic hears you.
obsws.EVENTS = 64 + 4 + 65536

-- The authentication string: base64(sha256(base64(sha256(password .. salt)) .. challenge)).
-- sha256 gives raw bytes, base64 encodes them.
function obsws.authentication(password, salt, challenge, sha256, base64)
  local secret = base64(sha256(password .. salt))
  return base64(sha256(secret .. challenge))
end

-- The Identify message (op 1) for hello's data, or nil and a problem when OBS wants a password
-- and there's none.
function obsws.identify(hello, password, sha256, base64)
  local data = { rpcVersion = obsws.RPC_VERSION, eventSubscriptions = obsws.EVENTS }
  local auth = hello and hello.authentication
  if auth then
    if not password or password == "" then return nil, "OBS asks for its WebSocket password" end
    data.authentication = obsws.authentication(password, auth.salt, auth.challenge, sha256, base64)
  end
  return { op = 1, d = data }
end

-- A request (op 6).
function obsws.request(kind, id, data)
  local message = { op = 6, d = { requestType = kind, requestId = tostring(id) } }
  if data and next(data) then message.d.requestData = data end
  return message
end

-- What a message from OBS is: { kind = "hello" | "identified" | "response" | "event", … }.
function obsws.read(message)
  if type(message) ~= "table" or type(message.d) ~= "table" then return { kind = "unknown" } end
  local op, d = message.op, message.d
  if op == 0 then return { kind = "hello", hello = d } end
  if op == 2 then return { kind = "identified" } end
  if op == 7 then
    local status = d.requestStatus or {}
    return { kind = "response", id = d.requestId, ok = status.result == true, code = status.code,
      problem = status.comment, data = d.responseData or {} }
  end
  if op == 5 then return { kind = "event", event = d.eventType, data = d.eventData or {} } end
  return { kind = "unknown" }
end

-- The scenes omv's setup makes, and the sources in each, in order from the back.
obsws.SCENES = {
  { name = "Screen", sources = { "Stage" } },
  { name = "Screen + camera", sources = { "Stage", "Camera (corner)" } },
  { name = "Slides + camera", sources = { "Stage", "Camera (corner)" } },
  { name = "Camera", sources = { "Camera" } },
}

-- Where the corner camera goes on a canvas: the bottom right, a fifth of its width.
function obsws.cornerTransform(width, height)
  local w = math.floor(width / 5)
  local h = math.floor(w * 9 / 16)
  local margin = math.floor(width / 40)
  return { positionX = width - w - margin, positionY = height - h - margin, boundsType = "OBS_BOUNDS_SCALE_INNER",
    boundsWidth = w, boundsHeight = h, boundsAlignment = 0, alignment = 5 }
end

-- The crop, in the screen capture's pixels, that leaves area of the screen full: both in
-- points, scale the screen's pixels a point. The stage's 16:9 below the notch fills the canvas.
function obsws.cropFor(full, area, scale)
  scale = scale or 1
  local function pixels(points) return math.max(0, math.floor(points * scale + 0.5)) end
  return {
    cropLeft = pixels(area.x - full.x),
    cropTop = pixels(area.y - full.y),
    cropRight = pixels((full.x + full.w) - (area.x + area.w)),
    cropBottom = pixels((full.y + full.h) - (area.y + area.h)),
  }
end

-- A new password for OBS's WebSocket server: 24 letters and digits from bytes.
function obsws.password(bytes)
  local alphabet = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"
  local out = {}
  for index = 1, 24 do
    local byte = bytes:byte(index) or index
    local at = byte % #alphabet + 1
    out[#out + 1] = alphabet:sub(at, at)
  end
  return table.concat(out)
end

return obsws
