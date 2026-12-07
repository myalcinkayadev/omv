-- The recording notes strip: the lesson's Markdown, a few steps at a time, on a screen that
-- isn't recorded, at its top under the camera or at its bottom. Drawn with hs.canvas, so it
-- stays while omv's cards open and close; mirrored for a mirror-glass prompter. Ctrl+Option+N
-- and P, or a clicker's keys set in [keys], move through it. Each step can be read at a glance.

local recnotes = require("recnotes")

local strip = {}

local canvas = nil
local steps = {}
local index = 1
local options = {}
local watcher = nil
local path = nil
local footer = nil

local WIDTH_SHARE = 0.62
local PADDING = 18

local function readText(file)
  local handle = io.open(file, "r")
  if not handle then return nil end
  local text = handle:read("*a")
  handle:close()
  return text
end

-- Called with the steps and the place after each change, for the phone prompter.
strip.onChange = nil

local function draw()
  if strip.onChange then pcall(strip.onChange, steps, index) end
  if not canvas then return end
  local frame = canvas:frame()
  local shown = recnotes.window(steps, index, options.lines)
  local elements = {
    { type = "rectangle", action = "fill", fillColor = { white = 0, alpha = 0.88 }, roundedRectRadii = { xRadius = 14, yRadius = 14 } },
  }
  local y = PADDING
  local lineHeight = math.floor(options.size * 1.45)
  if #shown == 0 then
    shown = { { text = path and ("No notes in " .. path) or "No notes" } }
  end
  for position, step in ipairs(shown) do
    local size = position == 1 and options.size or math.floor(options.size * 0.8)
    local color = position == 1 and { white = 1, alpha = 1 } or { white = 0.62, alpha = 1 }
    local text = step.heading and ("§ " .. step.text) or step.text
    elements[#elements + 1] = {
      type = "text", text = hs.styledtext.new(text, {
        font = { name = step.heading and ".AppleSystemUIFontBold" or ".AppleSystemUIFont", size = size },
        color = color, paragraphStyle = { alignment = "center", lineBreak = "truncateTail" },
      }),
      frame = { x = PADDING, y = y, w = frame.w - 2 * PADDING, h = lineHeight * 2 },
    }
    y = y + (position == 1 and lineHeight * 2 or lineHeight)
  end
  -- The recording keys, so they're in sight while you read, at the left of the place.
  if footer then
    elements[#elements + 1] = {
      type = "text", text = hs.styledtext.new(footer, { font = { size = 11 }, color = { white = 0.55, alpha = 1 }, paragraphStyle = { alignment = "left" } }),
      frame = { x = PADDING, y = frame.h - 20, w = frame.w - 2 * PADDING - 60, h = 16 },
    }
  end
  local counter = (#steps > 0) and (index .. " / " .. #steps) or ""
  elements[#elements + 1] = {
    type = "text", text = hs.styledtext.new(counter, { font = { size = 11 }, color = { white = 0.45, alpha = 1 }, paragraphStyle = { alignment = "right" } }),
    frame = { x = PADDING, y = frame.h - 20, w = frame.w - 2 * PADDING, h = 16 },
  }
  if options.mirror then
    local mirrored = hs.canvas.matrix.identity():translate(frame.w, 0):scale(-1, 1)
    for _, element in ipairs(elements) do element.transformation = mirrored end
  end
  canvas:replaceElements(elements)
end

local function load()
  steps = recnotes.parse(readText(path) or "")
  index = recnotes.clamp(steps, index)
  draw()
end

-- Shows the notes in file on screen; onStage warns that the stage would record them. Without
-- a screen the notes are kept and followed but not drawn, for the phone. Returns whether the
-- notes show.
function strip.show(file, screen, workflow, onStage)
  strip.hide()
  path, index = file, 1
  options = { lines = workflow.notesLines or 3, size = workflow.notesSize or 30, mirror = workflow.mirror, at = workflow.notesAt or "top" }
  if not screen then
    load()
    watcher = hs.pathwatcher.new(file, function() load() end):start()
    return true
  end
  local full = screen:fullFrame()
  local lineHeight = math.floor(options.size * 1.45)
  local height = PADDING * 2 + lineHeight * 2 + lineHeight * math.max(0, options.lines - 1) + 16
  local width = math.floor(full.w * WIDTH_SHARE)
  local y = options.at == "top" and (screen:frame().y + 6) or (full.y + full.h - height - 12)
  canvas = hs.canvas.new({ x = full.x + math.floor((full.w - width) / 2), y = y, w = width, h = height })
  canvas:level(hs.canvas.windowLevels.floating)
  canvas:behavior({ "canJoinAllSpaces", "stationary" })
  load()
  canvas:show()
  -- Saved in an editor, the notes change at once, keeping your place.
  watcher = hs.pathwatcher.new(file, function() load() end):start()
  if onStage then hs.alert.show("The notes are on the recorded screen: record a window, or set notes on", 3) end
  return true
end

-- A line under the notes, such as the recording keys; nil takes it away.
function strip.setFooter(text)
  footer = text
  draw()
end

function strip.hide()
  strip.onChange = nil
  footer = nil
  if watcher then watcher:stop() end
  if canvas then canvas:delete() end
  watcher, canvas = nil, nil
end

function strip.next()
  index = recnotes.clamp(steps, index + 1)
  draw()
end

function strip.previous()
  index = recnotes.clamp(steps, index - 1)
  draw()
end

function strip.line() return index end

function strip.goTo(line)
  index = recnotes.clamp(steps, line)
  draw()
end

function strip.steps() return steps end

function strip.heading() return recnotes.headingAt(steps, index) end

return strip
