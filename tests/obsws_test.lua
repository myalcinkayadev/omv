-- Behavior of obs-websocket 5's messages: identifying, with and without a password, requests,
-- and reading OBS's answers. Hashing is faked, to check what goes into it and in what order.
-- Run through obsws_test.sh with luajit.

local check = dofile(arg[1] .. "/tests/check.lua")
local obsws = require("obsws")

local function sha256(text) return "H(" .. text .. ")" end
local function base64(text) return "B(" .. text .. ")" end

check.that("should hash the password with the salt, then with the challenge",
  obsws.authentication("pw", "salt", "chal", sha256, base64) == "B(H(B(H(pwsalt))chal))")

local plain = obsws.identify({ rpcVersion = 1 }, nil, sha256, base64)
check.that("should identify without a password when OBS asks for none", plain.op == 1 and plain.d.authentication == nil and plain.d.rpcVersion == 1)
check.that("should ask for recording, scene and mic meter events", plain.d.eventSubscriptions == 64 + 4 + 65536)
local withAuth = obsws.identify({ authentication = { salt = "s", challenge = "c" } }, "pw", sha256, base64)
check.that("should answer OBS's challenge", withAuth.d.authentication == "B(H(B(H(pws))c))")
local refused, problem = obsws.identify({ authentication = { salt = "s", challenge = "c" } }, nil, sha256, base64)
check.that("should say OBS wants a password when there's none", refused == nil and problem:find("password") ~= nil)

local request = obsws.request("SetCurrentProgramScene", 7, { sceneName = "Camera" })
check.that("should send a request with a string id", request.op == 6 and request.d.requestId == "7" and request.d.requestData.sceneName == "Camera")
check.that("should leave out empty request data", obsws.request("StartRecord", 1).d.requestData == nil)

check.that("should read a hello", obsws.read({ op = 0, d = { rpcVersion = 1 } }).kind == "hello")
check.that("should read identified", obsws.read({ op = 2, d = {} }).kind == "identified")
local response = obsws.read({ op = 7, d = { requestId = "3", requestStatus = { result = true, code = 100 }, responseData = { outputPath = "/m/a.mp4" } } })
check.that("should read a response", response.kind == "response" and response.id == "3" and response.ok and response.data.outputPath == "/m/a.mp4")
local failed = obsws.read({ op = 7, d = { requestId = "4", requestStatus = { result = false, code = 600, comment = "No scene" } } })
check.that("should read a failed response's reason", not failed.ok and failed.problem == "No scene")
local event = obsws.read({ op = 5, d = { eventType = "RecordStateChanged", eventData = { outputState = "OBS_WEBSOCKET_OUTPUT_STOPPED" } } })
check.that("should read an event", event.kind == "event" and event.event == "RecordStateChanged")
check.that("should read anything else as unknown", obsws.read("x").kind == "unknown" and obsws.read({ op = 9, d = {} }).kind == "unknown")

local corner = obsws.cornerTransform(1920, 1080)
check.that("should put the corner camera at the bottom right", corner.boundsWidth == 384 and corner.positionX == 1920 - 384 - 48 and corner.positionY == 1080 - 216 - 48)
local made = obsws.password(string.rep("\200", 32))
check.that("should make a 24-character password of letters and digits", #made == 24 and made:match("^[%w]+$") ~= nil)
check.that("should make different passwords from different bytes", obsws.password("abcdefghijklmnopqrstuvwx") ~= obsws.password("bcdefghijklmnopqrstuvwxy"))

local crop = obsws.cropFor({ x = 0, y = 0, w = 1512, h = 982 }, { x = 0, y = 32, w = 1512, h = 850.5 }, 2)
check.that("should crop the notch's strip off the top", crop.cropTop == 64 and crop.cropLeft == 0 and crop.cropRight == 0)
check.that("should crop what's below 16:9 off the bottom", crop.cropBottom == 199)
check.that("should never crop by less than nothing", obsws.cropFor({ x = 0, y = 0, w = 10, h = 10 }, { x = -1, y = 0, w = 12, h = 10 }).cropLeft == 0)

check.finish()
