-- Recording workflows: ~/.config/omv/recording, omv's own workflows, and everything about a
-- recording that can be worked out without Hammerspoon: which workflow a name means once
-- `like` and the defaults are merged in, where takes go and what they are called, the stage's
-- frame, the keys, and the text of chapters, captions and ffmpeg's list of takes to join.
-- A workflow is a set of parts, each optional: the desk (what goes quiet), the stage (what is
-- recorded), the recorder, takes, notes, voice and the after steps.
-- Has no Hammerspoon dependency, so the Lua tests can run it with luajit.

local recording = {}

recording.PATH = (os.getenv("HOME") or "") .. "/.config/omv/recording"

local RECORDERS = { obs = true, mac = true, app = true, none = true }
local TAKES = { files = true, marks = true, off = true }
local ASPECTS = { ["16:9"] = { 16, 9 }, ["16:10"] = { 16, 10 }, ["9:16"] = { 9, 16 }, ["1:1"] = { 1, 1 }, ["4:3"] = { 4, 3 }, any = false }
local BAR = { hidden = true, dot = true, leave = true }
local NOTES_AT = { top = true, bottom = true }
local VOICE = { me = true, clone = true }
local AFTER = { narrate = true, join = true, captions = true, chapters = true, ["cut silence"] = true, ["open in"] = true, run = true, normalize = true,
  thumbnail = true, description = true }
local DESCRIPTION_FOR = { youtube = true, udemy = true }
local ENGINES = { elevenlabs = true, chatterbox = true, ["personal-voice"] = true }
local SCRAPPED = { keep = true, delete = true }

-- The actions a key, the command line or a link can run while a workflow is on.
recording.ACTIONS = { "keep", "retake", "mark", "stop", "next", "previous", "scene", "fit", "undo" }

-- Every workflow starts from these; the file's top lines change them for all.
recording.DEFAULTS = {
  recorder = "mac",
  stage = "laptop",
  aspect = "16:9",
  fit = true,
  takes = "files",
  countdown = 3,
  folder = "~/Movies/omv/{lesson}",
  scrapped = "keep",
  dnd = true,
  music = true,
  notices = true,
  hide = {},
  hideWorkspaces = { "5", "6" },
  bar = "hidden",
  fontSize = nil,
  notes = nil,
  notesOn = nil,
  notesAt = "top",
  notesLines = 3,
  notesSize = 30,
  notesFollow = "keys",
  prompterSize = 44,
  phoneTaps = "off",
  prompterPort = 8317,
  review = true,
  checks = true,
  micCheck = true,
  lowDisk = 5,
  silentAfter = 10,
  mirror = false,
  voice = "me",
  after = {},
  scenes = {},
  scene = nil,
  run = nil,
}

-- omv's own workflows; a [workflow NAME] section with the same name changes one, a new name adds one.
recording.BUILTIN = {
  lecture = { recorder = "obs", scene = "Slides + camera", notes = "presenter", after = { "join", "captions", "chapters" } },
  code = { recorder = "obs", scene = "Screen + camera", fontSize = 22, after = { "join", "captions", "chapters" } },
  ["talking-head"] = { recorder = "obs", scene = "Camera", aspect = "any", fit = false, notesAt = "top", after = { "join", "captions" } },
  whiteboard = { recorder = "obs", scene = "Screen", after = { "join", "captions" } },
  ["slides-app"] = { recorder = "app", takes = "off", fit = false, notes = "presenter" },
  quick = { recorder = "mac", takes = "off", folder = "~/Desktop", countdown = 0, dnd = true, music = true, hideWorkspaces = {} },
  live = { recorder = "none", takes = "off", fit = false, bar = "leave" },
  -- Reading omv's script aloud, for voice-train to clone your voice from.
  ["voice-sample"] = { recorder = "mac", takes = "files", folder = "~/.local/share/omv/voice-clone/samples", notes = "voice-script",
    aspect = "any", fit = false, countdown = 3, after = {}, hideWorkspaces = { "5", "6" } },
}

-- The order the palette lists them in.
recording.BUILTIN_ORDER = { "lecture", "code", "talking-head", "whiteboard", "slides-app", "quick", "live", "voice-sample" }

-- The keys while a workflow is on. Ctrl+Option, as omv's window sizing uses, with letters it leaves free.
recording.KEYS = {
  keep = "ctrl-alt-r",
  retake = "ctrl-alt-x",
  mark = "ctrl-alt-m",
  stop = "ctrl-alt-q",
  next = "ctrl-alt-n",
  previous = "ctrl-alt-p",
  fit = "ctrl-alt-f",
  undo = "ctrl-alt-z",
  scene1 = "ctrl-alt-1",
  scene2 = "ctrl-alt-2",
  scene3 = "ctrl-alt-3",
  scene4 = "ctrl-alt-4",
}

-- Written the first time the card's "Edit workflows…" opens the file.
recording.TEMPLATE = [[
# Recording workflows. Saved, it's read the next time a workflow starts.
# Lines here, above any [workflow], apply to every workflow.
folder    = ~/Movies/omv/{lesson}   # {lesson}, {workflow} and {date} are filled in
countdown = 3
# camera on = DELL                  # the screen your camera sits on; notes go there

# A section with one of omv's names changes it: lecture, code, talking-head, whiteboard,
# slides-app, quick, live. A new name adds a workflow; like = starts from another.
# [workflow code]
# stage     = laptop                # the screen recorded: laptop, main, screen 2, or a name
# aspect    = 16:9                  # 16:9, 16:10, 4:3, 9:16, 1:1 or any
# recorder  = obs                   # obs, mac, app or none
# scene     = Screen + camera       # OBS's scene; scene 1 = … to scene 4 = … for the keys
# font size = 22                    # Ghostty while it's on
# hide      = Slack, Messages       # apps hidden, besides workspaces 5 and 6
# notes     = ~/Course/notes/{lesson}.md
# notes on  = phone                 # the notes on your iPhone, as a prompter; see omv record phone
# notes follow = voice             # the notes move on as you say them; keys moves them by hand
# after     = join, captions, chapters, thumbnail, description

# [course]                          # the lessons in order: the Record card offers the next
# name     = Software Architecture
# workflow = code
# notes    = ~/Course/notes         # a lesson's notes are found by its name or number
# lesson   = 01 Intro | talking-head
# lesson   = 02 Layers
# description for = youtube         # or udemy

# [keys]
# keep   = ctrl-alt-r               # start a take, or keep it
# retake = ctrl-alt-x
# next   = pagedown                 # a presentation clicker, while omv's notes show

# [obs]
# port     = 4455                   # omv starts OBS with its own WebSocket password
# password = …                      # only when you start OBS yourself with a password set
# canvas   = 1920x1080

# [voice]
# engine    = chatterbox            # or elevenlabs, personal-voice
# languages = tr-TR, en-US
]]

recording.VOICE_DEFAULTS = { engine = "chatterbox", languages = { "en-US" }, match = true }
recording.OBS_DEFAULTS = { port = 4455, collection = "omv", profile = "omv", canvas = "1920x1080", fps = 30 }

local function trim(text)
  return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function items(text)
  local found = {}
  for item in tostring(text or ""):gmatch("[^,]+") do
    item = trim(item)
    if item ~= "" then found[#found + 1] = item end
  end
  return found
end
recording.items = items

local function copy(value)
  if type(value) ~= "table" then return value end
  local out = {}
  for key, inner in pairs(value) do out[key] = copy(inner) end
  return out
end

local function onOff(value)
  local lower = value:lower()
  if lower == "on" or lower == "yes" or lower == "true" then return true end
  if lower == "off" or lower == "no" or lower == "false" then return false end
  return nil
end

local function whole(value, low, high)
  local number = value:match("^%d+$") and tonumber(value) or nil
  if not number or number < low or number > high then return nil end
  return number
end

-- A key as written in the file, such as ctrl-alt-x or pagedown: { mods, key }, or nil.
function recording.parseKey(text)
  local parts = {}
  for part in tostring(text or ""):lower():gmatch("[^-]+") do parts[#parts + 1] = trim(part) end
  if #parts == 0 then return nil end
  local key = parts[#parts]
  if key == "" then return nil end
  local names = { ctrl = "ctrl", control = "ctrl", alt = "alt", option = "alt", opt = "alt", cmd = "cmd", command = "cmd", shift = "shift" }
  local mods = {}
  for index = 1, #parts - 1 do
    local mod = names[parts[index]]
    if not mod then return nil end
    mods[#mods + 1] = mod
  end
  return { mods = mods, key = key }
end

-- How a key reads in the key list: Ctrl+Option+X.
function recording.keyLabel(text)
  local parsed = recording.parseKey(text)
  if not parsed then return tostring(text) end
  local words = { ctrl = "Ctrl", alt = "Option", cmd = "Cmd", shift = "Shift" }
  local out = {}
  for _, mod in ipairs(parsed.mods) do out[#out + 1] = words[mod] end
  local key = parsed.key
  out[#out + 1] = #key == 1 and key:upper() or (key:sub(1, 1):upper() .. key:sub(2))
  return table.concat(out, "+")
end

-- Fills workflow from one key = value line; gives a problem, or nil.
local function workflowSetting(workflow, key, value)
  if key == "like" then workflow.like = value:lower()
  elseif key == "recorder" then
    if not RECORDERS[value:lower()] then return "recorder is obs, mac, app or none" end
    workflow.recorder = value:lower()
  elseif key == "stage" then workflow.stage = value
  elseif key == "aspect" then
    if ASPECTS[value:lower()] == nil then return "aspect is 16:9, 16:10, 4:3, 9:16, 1:1 or any" end
    workflow.aspect = value:lower()
  elseif key == "review" or key == "checks" or key == "mic check" then
    local flag = onOff(value)
    if flag == nil then return key .. " is on or off" end
    workflow[key == "mic check" and "micCheck" or key] = flag
  elseif key == "low disk" then
    local number = whole(value, 0, 1000)
    if not number then return "low disk is 0 to 1000 GB" end
    workflow.lowDisk = number
  elseif key == "silent after" then
    local number = whole(value, 0, 600)
    if not number then return "silent after is 0 to 600 seconds" end
    workflow.silentAfter = number
  elseif key == "thumbnail at" then
    if not recording.seconds(value) then return "thumbnail at is a time in the joined video, like 1:30" end
    workflow.thumbnailAt = recording.seconds(value)
  elseif key == "fit" or key == "dnd" or key == "mirror" then
    local flag = onOff(value)
    if flag == nil then return key .. " is on or off" end
    workflow[key] = flag
  elseif key == "music" then
    local flag = value:lower() == "pause" or onOff(value)
    if value:lower() == "leave" then flag = false end
    if flag == nil then return "music is pause or leave" end
    workflow.music = flag
  elseif key == "notices" then
    local lower = value:lower()
    if lower ~= "hold" and lower ~= "leave" then return "notices is hold or leave" end
    workflow.notices = lower == "hold"
  elseif key == "takes" then
    if not TAKES[value:lower()] then return "takes is files, marks or off" end
    workflow.takes = value:lower()
  elseif key == "countdown" then
    local number = whole(value, 0, 10)
    if not number then return "countdown is 0 to 10 seconds" end
    workflow.countdown = number
  elseif key == "folder" then workflow.folder = value
  elseif key == "scrapped" then
    if not SCRAPPED[value:lower()] then return "scrapped is keep or delete" end
    workflow.scrapped = value:lower()
  elseif key == "hide" then workflow.hide = items(value)
  elseif key == "hide workspaces" then workflow.hideWorkspaces = items(value)
  elseif key == "bar" then
    if not BAR[value:lower()] then return "bar is hidden, dot or leave" end
    workflow.bar = value:lower()
  elseif key == "font size" then
    local number = whole(value, 8, 72)
    if not number then return "font size is 8 to 72" end
    workflow.fontSize = number
  elseif key == "notes" then workflow.notes = (value:lower() == "off") and false or value
  elseif key == "notes on" then workflow.notesOn = value:lower() == "phone" and "phone" or value
  elseif key == "notes at" then
    if not NOTES_AT[value:lower()] then return "notes at is top or bottom" end
    workflow.notesAt = value:lower()
    workflow.notesAtSet = true
  elseif key == "prompter size" then
    local number = whole(value, 16, 160)
    if not number then return "prompter size is 16 to 160" end
    workflow.prompterSize = number
  elseif key == "prompter port" then
    local number = whole(value, 1024, 65535)
    if not number then return "prompter port is 1024 to 65535" end
    workflow.prompterPort = number
  elseif key == "phone taps" then
    local lower = value:lower()
    if lower ~= "off" and lower ~= "keep" and lower ~= "next" then return "phone taps is off, keep or next" end
    workflow.phoneTaps = lower
  elseif key == "notes lines" then
    local number = whole(value, 1, 12)
    if not number then return "notes lines is 1 to 12" end
    workflow.notesLines = number
  elseif key == "notes size" then
    local number = whole(value, 12, 96)
    if not number then return "notes size is 12 to 96" end
    workflow.notesSize = number
  elseif key == "notes follow" then
    local lower = value:lower()
    if lower ~= "keys" and lower ~= "voice" then return "notes follow is keys or voice" end
    workflow.notesFollow = lower
  elseif key == "voice" then
    if not VOICE[value:lower()] then return "voice is me or clone" end
    workflow.voice = value:lower()
  elseif key == "after" then
    local steps = {}
    for _, step in ipairs(items(value)) do
      local lower = step:lower()
      if not AFTER[lower] then return "after knows narrate, join, captions, chapters, normalize, cut silence, thumbnail, description, open in and run, not " .. step end
      steps[#steps + 1] = lower
    end
    workflow.after = steps
  elseif key == "open in" then workflow.openIn = value
  elseif key == "run" then workflow.run = value
  elseif key == "scene" then workflow.scene = value
  elseif key:match("^scene %d$") then
    workflow.scenes = workflow.scenes or {}
    workflow.scenes[tonumber(key:match("%d"))] = value
  elseif key == "camera on" then workflow.cameraOn = value
  else return "unknown setting " .. key end
  return nil
end

local function voiceSetting(voice, key, value)
  if key == "engine" then
    if not ENGINES[value:lower()] then return "engine is elevenlabs, chatterbox or personal-voice" end
    voice.engine = value:lower()
  elseif key == "language" or key == "languages" then voice.languages = items(value)
  elseif key == "match" then
    local flag = onOff(value)
    if flag == nil then return "match is on or off" end
    voice.match = flag
  elseif key == "voice id" then voice.voiceId = value
  elseif key == "reference" then voice.reference = value
  else return "unknown setting " .. key end
  return nil
end

-- A lesson line: "03 Caching", or "03 Caching | code" to record it with workflow code. A
-- list's "- " or "* " before it goes.
function recording.lessonLine(text)
  local line = trim((tostring(text or ""):gsub("^%s*[-*]%s+", "")))
  if line == "" or line:match("^#") then return nil end
  local name, workflow = line:match("^(.-)%s*|%s*(%S+)%s*$")
  if name and name ~= "" then return { name = name, workflow = workflow:lower() } end
  return { name = line }
end

-- A lessons file: one lesson a line, in order; blank lines and # comments skipped.
function recording.parseLessons(text)
  local lessons = {}
  for line in (tostring(text or "") .. "\n"):gmatch("([^\n]*)\n") do
    local lesson = recording.lessonLine(line)
    if lesson then lessons[#lessons + 1] = lesson end
  end
  return lessons
end

local function courseSetting(course, key, value)
  if key == "name" then course.name = value
  elseif key == "lesson" then
    local lesson = recording.lessonLine(value)
    if lesson then course.lessons[#course.lessons + 1] = lesson end
  elseif key == "lessons" then course.lessonsFile = value
  elseif key == "notes" then course.notes = value
  elseif key == "workflow" then course.workflow = value:lower()
  elseif key == "description for" then
    if not DESCRIPTION_FOR[value:lower()] then return "description for is youtube or udemy" end
    course.descriptionFor = value:lower()
  elseif key == "describe with" then course.describeWith = value
  else return "unknown setting " .. key end
  return nil
end

local function obsSetting(obs, key, value)
  if key == "port" then
    local number = whole(value, 1, 65535)
    if not number then return "port is a number up to 65535" end
    obs.port = number
  elseif key == "password" then obs.password = value
  elseif key == "collection" then obs.collection = value
  elseif key == "profile" then obs.profile = value
  elseif key == "canvas" then
    if not value:match("^%d+x%d+$") then return "canvas is written like 1920x1080" end
    obs.canvas = value
  elseif key == "fps" then
    local number = whole(value, 10, 120)
    if not number then return "fps is 10 to 120" end
    obs.fps = number
  else return "unknown setting " .. key end
  return nil
end

-- The file's text, or nil without one: { top = { settings for every workflow }, workflows =
-- { [name] = settings }, keys = { action = "ctrl-alt-x" }, voice, problems }.
function recording.parse(text)
  local list = { top = {}, workflows = {}, keys = copy(recording.KEYS), voice = copy(recording.VOICE_DEFAULTS), obs = copy(recording.OBS_DEFAULTS), problems = {}, order = {},
    course = { lessons = {}, descriptionFor = "youtube" } }
  if text == nil then return list end
  local current, seen, number = nil, {}, 0
  local function problem(line, reason) list.problems[#list.problems + 1] = "line " .. line .. ": " .. reason end
  for line in (tostring(text) .. "\n"):gmatch("([^\n]*)\n") do
    number = number + 1
    local plain = trim((line:gsub("%s#.*$", ""):gsub("^#.*$", "")))
    local header = plain:match("^%[(.*)%]$")
    if header then
      header = trim(header):gsub("%s+", " "):lower()
      local name = header:match("^workflow (.+)$")
      current = nil
      if name then
        if not name:match("^[a-z0-9][a-z0-9-]*$") then problem(number, "a workflow's name is letters, digits and -")
        elseif seen[header] then problem(number, "workflow " .. name .. " is already on line " .. seen[header])
        else
          seen[header] = number
          list.workflows[name] = {}
          list.order[#list.order + 1] = name
          current = { kind = "workflow", value = list.workflows[name] }
        end
      elseif header == "keys" then current = { kind = "keys" }
      elseif header == "voice" then current = { kind = "voice" }
      elseif header == "obs" then current = { kind = "obs" }
      elseif header == "course" then current = { kind = "course" }
      else problem(number, "unknown section " .. header .. "; it's [workflow NAME], [course], [keys], [obs] or [voice]") end
    elseif plain ~= "" then
      local key, value = plain:match("^([^=]-)%s*=%s*(.-)$")
      key = key and trim(key):lower():gsub("%s+", " ")
      if not key or key == "" or value == "" then problem(number, "expected name = value")
      elseif not current then
        local reason = workflowSetting(list.top, key, value)
        if reason then problem(number, reason) end
      elseif current.kind == "workflow" then
        local reason = workflowSetting(current.value, key, value)
        if reason then problem(number, reason) end
      elseif current.kind == "keys" then
        if key == "after keep" then list.afterKeep = value
        elseif not recording.parseKey(value) then problem(number, value .. " isn't a key; write it like ctrl-alt-x")
        elseif recording.KEYS[key] == nil then problem(number, "no action named " .. key)
        else list.keys[key] = value end
      elseif current.kind == "obs" then
        local reason = obsSetting(list.obs, key, value)
        if reason then problem(number, reason) end
      elseif current.kind == "course" then
        local reason = courseSetting(list.course, key, value)
        if reason then problem(number, reason) end
      else
        local reason = voiceSetting(list.voice, key, value)
        if reason then problem(number, reason) end
      end
    end
  end
  return list
end

-- Every workflow's name: omv's own in order, then the file's new ones.
function recording.names(list)
  local names, seen = {}, {}
  for _, name in ipairs(recording.BUILTIN_ORDER) do names[#names + 1] = name; seen[name] = true end
  for _, name in ipairs(list.order or {}) do
    if not seen[name] then names[#names + 1] = name; seen[name] = true end
  end
  return names
end

local function merge(into, from)
  for key, value in pairs(from or {}) do
    if key ~= "like" then into[key] = copy(value) end
  end
end

-- The settings of workflow name, with the defaults, the file's top lines, omv's own workflow
-- of that name and every `like` merged in, or nil and a problem.
function recording.resolve(list, name)
  name = tostring(name or ""):lower()
  local chain, visiting = {}, {}
  local current = name
  while current do
    if visiting[current] then return nil, "workflow " .. name .. " is like itself, through " .. current end
    visiting[current] = true
    local own, builtin = list.workflows[current], recording.BUILTIN[current]
    if not own and not builtin then
      return nil, current == name and ("no workflow named " .. name) or ("workflow " .. name .. " is like " .. current .. ", which doesn't exist")
    end
    table.insert(chain, 1, { builtin = builtin, own = own })
    current = own and own.like or nil
  end
  local workflow = copy(recording.DEFAULTS)
  merge(workflow, list.top)
  for _, step in ipairs(chain) do
    merge(workflow, step.builtin)
    merge(workflow, step.own)
  end
  workflow.name = name
  -- A recorder that doesn't record has no takes.
  if workflow.recorder == "app" or workflow.recorder == "none" then workflow.takes = "off" end
  if workflow.notes == "off" then workflow.notes = false end
  -- A cloned voice narrates each take from its notes, before anything else runs on it.
  if workflow.voice == "clone" and workflow.takes == "files" then
    local steps = { "narrate" }
    for _, step in ipairs(workflow.after or {}) do
      if step ~= "narrate" then steps[#steps + 1] = step end
    end
    workflow.after = steps
  end
  return workflow
end

-- A lesson's name made safe for a folder: no slashes or leading dots.
function recording.safeName(text)
  local name = trim(text):gsub("[/:%c]", "-"):gsub("^%.+", "")
  if name == "" then return "Lesson" end
  return name
end

-- The folder takes go into: ~ and {lesson}, {workflow} and {date} filled in.
function recording.folder(workflow, lesson, home, time)
  local path = tostring(workflow.folder or recording.DEFAULTS.folder)
  path = path:gsub("^~", function() return home end)
  local fills = { lesson = recording.safeName(lesson or ""), workflow = workflow.name or "", date = os.date("%Y-%m-%d", time or 0) }
  path = path:gsub("{(%a+)}", function(word) return fills[word] or ("{" .. word .. "}") end)
  return (path:gsub("/+$", ""))
end

-- take-01, take-02 …: the take's file name without its extension.
function recording.takeName(number)
  return string.format("take-%02d", number)
end

-- The next take's number from the names of the files in the folder and in scrapped/, so a
-- lesson continued another day never overwrites a take.
function recording.nextTake(names)
  local highest = 0
  for _, name in ipairs(names or {}) do
    local number = tonumber(tostring(name):match("^take%-(%d+)%.") or "")
    if number and number > highest then highest = number end
  end
  return highest + 1
end

recording.VIDEO = { mov = true, mp4 = true, mkv = true, m4a = true, wav = true }

-- The kept takes in order, from the names of the files in the lesson folder.
function recording.keptTakes(names)
  local takes = {}
  for _, name in ipairs(names or {}) do
    local extension = tostring(name):match("^take%-%d+%.(%w+)$")
    if extension and recording.VIDEO[extension:lower()] then takes[#takes + 1] = name end
  end
  table.sort(takes, function(a, b) return tonumber(a:match("%d+")) < tonumber(b:match("%d+")) end)
  return takes
end

-- 01:02:03, or 02:03 under an hour: how YouTube reads chapter times.
function recording.clock(seconds)
  seconds = math.max(0, math.floor(seconds or 0))
  local hours, minutes, rest = math.floor(seconds / 3600), math.floor(seconds % 3600 / 60), seconds % 60
  if hours > 0 then return string.format("%02d:%02d:%02d", hours, minutes, rest) end
  return string.format("%02d:%02d", minutes, rest)
end

-- 00:01:02,345: SRT's time.
function recording.srtTime(seconds)
  seconds = math.max(0, seconds or 0)
  local millis = math.floor(seconds * 1000 + 0.5)
  return string.format("%02d:%02d:%02d,%03d", math.floor(millis / 3600000), math.floor(millis % 3600000 / 60000),
    math.floor(millis % 60000 / 1000), millis % 1000)
end

-- Chapters for the joined video: one per kept take, starting where it starts, named by its
-- first mark or by its number, plus the marks inside takes. YouTube wants the first at 00:00.
-- takes = { { duration, title, marks = { { at, title } } } }.
function recording.chapters(takes)
  local lines, start = {}, 0
  for index, take in ipairs(takes or {}) do
    lines[#lines + 1] = recording.clock(start) .. " " .. (take.title or ("Part " .. index))
    for _, mark in ipairs(take.marks or {}) do
      lines[#lines + 1] = recording.clock(start + mark.at) .. " " .. (mark.title or "Mark")
    end
    start = start + (take.duration or 0)
  end
  return table.concat(lines, "\n") .. (#lines > 0 and "\n" or "")
end

-- SRT text from segments = { { start, finish, text } }, in seconds. Long lines are kept to
-- about 42 characters a line, two lines a cue, as most players expect.
function recording.srt(segments)
  local out, index = {}, 0
  for _, segment in ipairs(segments or {}) do
    local text = trim(segment.text)
    if text ~= "" then
      index = index + 1
      local lines, line = {}, ""
      for word in text:gmatch("%S+") do
        if #line > 0 and #line + 1 + #word > 42 then lines[#lines + 1] = line; line = word
        else line = (#line > 0) and (line .. " " .. word) or word end
      end
      if line ~= "" then lines[#lines + 1] = line end
      out[#out + 1] = tostring(index)
      out[#out + 1] = recording.srtTime(segment.start) .. " --> " .. recording.srtTime(segment.finish)
      out[#out + 1] = table.concat(lines, "\n")
      out[#out + 1] = ""
    end
  end
  return table.concat(out, "\n")
end

-- ffmpeg's concat list for files: one "file '…'" line each, a quote in a name escaped.
function recording.concatList(files)
  local lines = {}
  for _, file in ipairs(files or {}) do
    lines[#lines + 1] = "file '" .. tostring(file):gsub("'", "'\\''") .. "'"
  end
  return table.concat(lines, "\n") .. (#lines > 0 and "\n" or "")
end

-- The marks file for one take: "time<tab>kind<tab>title" lines; kind is mark or retake.
function recording.marksText(marks)
  local lines = {}
  for _, mark in ipairs(marks or {}) do
    lines[#lines + 1] = string.format("%.2f\t%s\t%s", mark.at or 0, mark.kind or "mark", mark.title or "")
  end
  return table.concat(lines, "\n") .. (#lines > 0 and "\n" or "")
end

function recording.parseMarks(text)
  local marks = {}
  for line in tostring(text or ""):gmatch("[^\n]+") do
    local at, kind, title = line:match("^([%d%.]+)\t(%a+)\t?(.*)$")
    if at then marks[#marks + 1] = { at = tonumber(at), kind = kind, title = title ~= "" and title or nil } end
  end
  return marks
end

-- The largest frame of the aspect that fits in frame ({ x, y, w, h }), centred and on whole
-- points; the frame itself for "any".
function recording.fitFrame(frame, aspect)
  local ratio = ASPECTS[aspect or "any"]
  if not ratio then return { x = frame.x, y = frame.y, w = frame.w, h = frame.h } end
  local w, h = frame.w, math.floor(frame.w * ratio[2] / ratio[1])
  if h > frame.h then h = frame.h; w = math.floor(frame.h * ratio[1] / ratio[2]) end
  return { x = frame.x + math.floor((frame.w - w) / 2), y = frame.y + math.floor((frame.h - h) / 2), w = w, h = h }
end

-- What the command line or a link asks: { action, workflow, lesson, scene }, or nil and a
-- problem. "code 03 Caching" starts workflow code for lesson "03 Caching".
function recording.command(words, names)
  local first = tostring(words[1] or ""):lower()
  if first == "" or first == "toggle" then return { action = "toggle" } end
  if first == "scene" then
    local number = tonumber(words[2] or "")
    if not number then return nil, "scene takes a number" end
    return { action = "scene", scene = number }
  end
  for _, action in ipairs(recording.ACTIONS) do
    if first == action then return { action = action } end
  end
  if first == "continue" or first == "review" or first == "course" then return { action = first } end
  if first == "phone" then return { action = "phone", fresh = tostring(words[2] or ""):lower() == "new" } end
  if first == "start" or first == "setup" or first == "fix" or first == "voice-train" then return { action = first } end
  for _, name in ipairs(names or {}) do
    if first == name then
      local rest = {}
      for index = 2, #words do rest[#rest + 1] = words[index] end
      return { action = "begin", workflow = name, lesson = #rest > 0 and table.concat(rest, " ") or nil }
    end
  end
  return nil, "no workflow or action named " .. first
end

-- The Recording card's editor: each setting a workflow's card steps through with Left and
-- Right, its key in the file, and its values in order. A value of false removes the line, so
-- the workflow takes omv's or the top lines' value again.
recording.EDITABLE = {
  { key = "recorder", field = "recorder", values = { "obs", "mac", "app", "none" } },
  { key = "stage", field = "stage", screens = true },
  { key = "aspect", field = "aspect", values = { "16:9", "16:10", "4:3", "9:16", "1:1", "any" } },
  { key = "takes", field = "takes", values = { "files", "marks", "off" } },
  { key = "countdown", field = "countdown", values = { 0, 1, 2, 3, 4, 5, 7, 10 } },
  { key = "font size", field = "fontSize", values = { false, 14, 16, 18, 20, 22, 24, 28, 32 } },
  { key = "bar", field = "bar", values = { "hidden", "dot", "leave" } },
  { key = "notes at", field = "notesAt", values = { "top", "bottom" } },
  { key = "notes follow", field = "notesFollow", values = { "keys", "voice" } },
  { key = "voice", field = "voice", values = { "me", "clone" } },
  { key = "phone taps", field = "phoneTaps", values = { "off", "keep", "next" } },
  { key = "scrapped", field = "scrapped", values = { "keep", "delete" } },
}

local function shown(value)
  if value == nil or value == false then return "—" end
  return tostring(value)
end

-- The editor's rows for a resolved workflow: { id = key, label, hint = its value }.
function recording.editRows(workflow)
  local rows = {}
  for _, setting in ipairs(recording.EDITABLE) do
    rows[#rows + 1] = { id = setting.key, label = setting.key:sub(1, 1):upper() .. setting.key:sub(2), hint = "‹ " .. shown(workflow[setting.field]) .. " ›" }
  end
  return rows
end

-- The value after (direction 1) or before (-1) current among a setting's values, wrapping;
-- screens are the stage's choices. nil for an unknown setting.
function recording.stepValue(key, current, direction, screens)
  for _, setting in ipairs(recording.EDITABLE) do
    if setting.key == key then
      local values = setting.screens and (screens or { "laptop", "main", "screen 2" }) or setting.values
      local at = 0
      for index, value in ipairs(values) do
        if tostring(value):lower() == tostring(current):lower() or (value == false and current == nil) then at = index end
      end
      if at == 0 then return values[direction > 0 and 1 or #values] end
      return values[(at - 1 + direction) % #values + 1]
    end
  end
  return nil
end

-- The settings file with a workflow's key set to value, or its line taken out for false, so
-- the workflow falls back. Comments and the other lines stay.
function recording.setSetting(text, name, key, value)
  if value == false then value = nil end
  return require("inifile").set(text or "", "workflow " .. name, key, value)
end

-- The field a file key fills, for reading the resolved value back.
function recording.fieldOf(key)
  for _, setting in ipairs(recording.EDITABLE) do
    if setting.key == key then return setting.field end
  end
  return nil
end

-- "1:30", "01:02:03" or "90" as seconds, or nil.
function recording.seconds(text)
  local parts = {}
  for part in tostring(text or ""):gmatch("[^:]+") do
    if not part:match("^%d+$") then return nil end
    parts[#parts + 1] = tonumber(part)
  end
  if #parts == 0 or #parts > 3 then return nil end
  local total = 0
  for _, part in ipairs(parts) do total = total * 60 + part end
  return total
end

-- The course's first lesson not yet recorded, and where it is, or nil when all are; recorded
-- says whether a lesson has kept takes.
function recording.nextLesson(lessons, recorded)
  for index, lesson in ipairs(lessons or {}) do
    if not recorded(lesson) then return lesson, index end
  end
  return nil
end

local function leadingNumber(name)
  return tonumber(tostring(name):match("^%s*(%d+)"))
end

-- The notes file for lesson among a folder's names: its own name and .md, else the Markdown
-- file with the same number in front ("3 caching.md" for "03 Caching"), else the one whose
-- name holds the lesson's title. nil when none does.
function recording.findNotes(names, lesson)
  local wanted = tostring(lesson)
  local markdown = {}
  for _, name in ipairs(names or {}) do
    if name:lower():match("%.md$") or name:lower():match("%.markdown$") then markdown[#markdown + 1] = name end
  end
  table.sort(markdown)
  for _, name in ipairs(markdown) do
    if name:gsub("%.%w+$", "") == wanted then return name end
  end
  local number = leadingNumber(wanted)
  if number then
    for _, name in ipairs(markdown) do
      if leadingNumber(name) == number then return name end
    end
  end
  local title = wanted:gsub("^%s*%d+[%s%.%-_]*", ""):lower()
  if title ~= "" then
    for _, name in ipairs(markdown) do
      local plain = name:lower():gsub("[%-_]", " ")
      if plain:find(title, 1, true) then return name end
    end
  end
  return nil
end

-- Warnings while a take records, from what was measured: sample = { freeBytes, skipped,
-- total (frames), silentSeconds, micMuted, micName, micWas }; limits = the workflow. Each is
-- { id, text }.
function recording.healthWarnings(sample, limits)
  local warnings = {}
  sample = sample or {}
  local function warn(id, text) warnings[#warnings + 1] = { id = id, text = text } end
  if sample.freeBytes and (limits.lowDisk or 0) > 0 and sample.freeBytes < limits.lowDisk * 1e9 then
    warn("disk", string.format("Disk nearly full: %.1f GB left", sample.freeBytes / 1e9))
  end
  if sample.micMuted then warn("muted", "The mic is muted") end
  if sample.micWas and sample.micName and sample.micWas ~= sample.micName then
    warn("mic", "The mic changed to " .. sample.micName)
  end
  if sample.silentSeconds and (limits.silentAfter or 0) > 0 and sample.silentSeconds >= limits.silentAfter then
    warn("silent", "Nothing heard for " .. math.floor(sample.silentSeconds) .. " s: is the mic on?")
  end
  if sample.total and sample.total >= 300 and (sample.skipped or 0) / sample.total > 0.01 then
    warn("frames", string.format("OBS dropped %d frames (%.0f%%)", sample.skipped, 100 * sample.skipped / sample.total))
  end
  return warnings
end

-- The warnings to show now: a new one at once, one still true again after every seconds.
-- shown = { [id] = when it last showed }, changed in place.
function recording.warningsDue(warnings, shown, now, every)
  local due = {}
  for _, warning in ipairs(warnings) do
    local last = shown[warning.id]
    if not last or now - last >= (every or 60) then
      due[#due + 1] = warning
      shown[warning.id] = now
    end
  end
  return due
end

-- The take review card's rows: each take with its length and the first words it says, newest
-- last; first = { [name] = text }, lengths = { [name] = seconds }.
function recording.reviewRows(takes, lengths, first)
  local rows = {}
  for _, name in ipairs(takes or {}) do
    local said = first and first[name]
    local hint = lengths and lengths[name] and recording.clock(lengths[name]) or "…"
    if said then hint = hint .. " · " .. (said == "" and "nothing heard" or ("“" .. (#said > 48 and (said:sub(1, 47) .. "…") or said) .. "”")) end
    rows[#rows + 1] = { id = name, icon = "󰎈", label = name:gsub("%.%w+$", ""), hint = hint }
  end
  return rows
end

-- An SRT file's text as plain sentences, without numbers and times.
function recording.srtPlain(text)
  local words = {}
  for line in (tostring(text or "") .. "\n"):gmatch("([^\n]*)\n") do
    local plain = trim(line:gsub("\r", ""))
    if plain ~= "" and not plain:match("^%d+$") and not plain:match("%-%->") then words[#words + 1] = plain end
  end
  return table.concat(words, " ")
end

-- A lesson's description from what the after steps made: kind is youtube or udemy; info =
-- { lesson, course, chapters (the chapters file's text), transcript (plain text), summary }.
-- Without a summary, the transcript's first two sentences stand in.
function recording.description(kind, info)
  local title = tostring(info.lesson or ""):gsub("^%s*%d+[%s%.%-_]*", "")
  if title == "" then title = tostring(info.lesson or "") end
  local summary = info.summary and trim(info.summary) or nil
  if not summary or summary == "" then
    local sentences = {}
    for sentence in (tostring(info.transcript or "") .. " "):gmatch("(.-[%.%?!])%s") do
      sentences[#sentences + 1] = trim(sentence)
      if #sentences == 2 then break end
    end
    summary = table.concat(sentences, " ")
  end
  local chapters = {}
  for line in tostring(info.chapters or ""):gmatch("[^\n]+") do
    local at, name = line:match("^(%S+)%s+(.+)$")
    if at then chapters[#chapters + 1] = { at = at, name = name } end
  end
  local out = {}
  if kind == "udemy" then
    if summary ~= "" then out[#out + 1] = summary; out[#out + 1] = "" end
    if #chapters > 1 then
      out[#out + 1] = "In this lecture:"
      for _, chapter in ipairs(chapters) do out[#out + 1] = "- " .. chapter.name end
    end
  else
    out[#out + 1] = title .. (info.course and info.course ~= "" and (" | " .. info.course) or "")
    out[#out + 1] = ""
    if summary ~= "" then out[#out + 1] = summary; out[#out + 1] = "" end
    -- YouTube makes chapters from three or more times, the first at 00:00.
    if #chapters >= 3 then
      out[#out + 1] = "Chapters"
      for _, chapter in ipairs(chapters) do out[#out + 1] = chapter.at .. " " .. chapter.name end
    end
  end
  while out[#out] == "" do out[#out] = nil end
  return table.concat(out, "\n") .. "\n"
end

-- What describe with is asked, on its stdin.
function recording.describePrompt(kind, info)
  return "Write a " .. (kind == "udemy" and "Udemy lecture" or "YouTube video") .. " description for the lesson \""
    .. tostring(info.lesson) .. "\"" .. (info.course and (" of the course \"" .. info.course .. "\"") or "")
    .. ". Two or three plain sentences on what it teaches, in the transcript's language, with no hype and no hashtags. Print only the description.\n\nTranscript:\n"
    .. tostring(info.transcript or "") .. "\n"
end

-- The meter's 0 to 1 for a level in dB: -60 dB and below is 0, -12 dB and above is 1.
recording.METER_FLOOR, recording.METER_CEILING = -60, -12
-- A level at or above this is a voice rather than the room.
recording.VOICE_DB = -42

function recording.meter(db)
  if not db then return 0 end
  return math.max(0, math.min(1, (db - recording.METER_FLOOR) / (recording.METER_CEILING - recording.METER_FLOOR)))
end

-- A peak magnitude, OBS's 0 to 1, in dB.
function recording.decibels(magnitude)
  return 20 * math.log10(math.max(magnitude or 0, 0.00001))
end

-- The mic check's verdict from the loudest level heard while you spoke: ok, quiet (heard, but
-- low) or silent.
function recording.micCheck(peakDb)
  if not peakDb or peakDb < recording.VOICE_DB then return "silent" end
  if peakDb < -30 then return "quiet" end
  return "ok"
end

-- The short names of the keys shown while recording, in order.
recording.STRIP = { { "keep", "keep" }, { "retake", "retake" }, { "mark", "mark" }, { "undo", "undo scrap" }, { "stop", "stop" } }

-- A key's short form, ⌃⌥R, for the strip under the notes.
function recording.keySymbol(text)
  local parsed = recording.parseKey(text)
  if not parsed then return tostring(text) end
  local symbols = { ctrl = "⌃", alt = "⌥", shift = "⇧", cmd = "⌘" }
  local out = {}
  for _, mod in ipairs(parsed.mods) do out[#out + 1] = symbols[mod] or "" end
  local key = parsed.key
  return table.concat(out) .. (#key == 1 and key:upper() or (key:sub(1, 1):upper() .. key:sub(2)))
end

-- "⌃⌥R keep · ⌃⌥X retake · …" from the keys in use.
function recording.keyStrip(keys)
  local parts = {}
  for _, entry in ipairs(recording.STRIP) do
    if keys[entry[1]] then parts[#parts + 1] = recording.keySymbol(keys[entry[1]]) .. " " .. entry[2] end
  end
  return table.concat(parts, " · ")
end

-- record-after.sh's progress line, "progress<tab>captions 2/5", as its text, or nil.
function recording.progress(line)
  local text = tostring(line or ""):match("^progress\t(.+)$")
  return text
end

-- The newest scrapped take among a scrapped folder's names, to bring back, or nil.
function recording.lastScrapped(names)
  local takes = recording.keptTakes(names)
  return takes[#takes]
end

-- What the bar shows: "● take 3", "rec 3 · 2 kept" between takes, or nil while off.
function recording.barText(state)
  if not state or not state.workflow then return nil end
  if state.phase == "recording" then return "● take " .. state.take end
  if state.phase == "countdown" then return "… take " .. state.take end
  return state.workflow .. " · " .. (state.kept or 0) .. " kept"
end

-- FFmpeg's metadata file with one chapter per line of chapters(takes), so the joined video
-- carries them: players and editors that read MP4 or MOV chapters list them.
function recording.ffmetadata(takes, total)
  local starts = {}
  local start = 0
  for index, take in ipairs(takes or {}) do
    starts[#starts + 1] = { at = start, title = take.title or ("Part " .. index) }
    for _, mark in ipairs(take.marks or {}) do
      if mark.kind ~= "retake" then starts[#starts + 1] = { at = start + mark.at, title = mark.title or "Mark" } end
    end
    start = start + (take.duration or 0)
  end
  total = total or start
  local lines = { ";FFMETADATA1" }
  for index, chapter in ipairs(starts) do
    local finish = starts[index + 1] and starts[index + 1].at or total
    lines[#lines + 1] = "[CHAPTER]"
    lines[#lines + 1] = "TIMEBASE=1/1000"
    lines[#lines + 1] = "START=" .. math.floor(chapter.at * 1000 + 0.5)
    lines[#lines + 1] = "END=" .. math.floor(finish * 1000 + 0.5)
    lines[#lines + 1] = "title=" .. chapter.title:gsub("[=;#\\\n]", "\\%0")
  end
  return table.concat(lines, "\n") .. "\n"
end

local function readFile(path)
  local file = path and io.open(path, "r")
  if not file then return nil end
  local text = file:read("*a")
  file:close()
  return text
end

-- The takes listed in a file of "duration<tab>marks file<tab>title" lines, as record-after.sh
-- writes it, with their marks read; retakes are left out of chapters.
local function takesFrom(path)
  local takes = {}
  for line in tostring(readFile(path) or ""):gmatch("[^\n]+") do
    local duration, marksPath, title = line:match("^([%d%.]+)\t([^\t]*)\t?(.*)$")
    if duration then
      local marks = {}
      for _, mark in ipairs(recording.parseMarks(readFile(marksPath))) do
        if mark.kind ~= "retake" then marks[#marks + 1] = mark end
      end
      takes[#takes + 1] = { duration = tonumber(duration), marks = marks, title = title ~= "" and title or nil }
    end
  end
  return takes
end

-- Segments from "segment<tab>start<tab>end<tab>text" lines, as dictate file prints them.
local function segmentsFrom(path, offset)
  local segments = {}
  for line in tostring(readFile(path) or ""):gmatch("[^\n]+") do
    local start, finish, text = line:match("^segment\t([%d%.]+)\t([%d%.]+)\t(.*)$")
    if start then segments[#segments + 1] = { start = tonumber(start) + (offset or 0), finish = tonumber(finish) + (offset or 0), text = text } end
  end
  return segments
end
recording.segmentsFrom = segmentsFrom

if arg and arg[0] and arg[0]:match("recording%.lua$") then
  if arg[1] == "chapters" then io.write(recording.chapters(takesFrom(arg[2])))
  elseif arg[1] == "ffmetadata" then io.write(recording.ffmetadata(takesFrom(arg[2])))
  elseif arg[1] == "srt" then
    -- srt <segments file> [offset] …: several takes' segments, each moved by its offset.
    local segments = {}
    for index = 2, #arg, 2 do
      for _, segment in ipairs(segmentsFrom(arg[index], tonumber(arg[index + 1] or "0"))) do segments[#segments + 1] = segment end
    end
    io.write(recording.srt(segments))
  elseif arg[1] == "description" or arg[1] == "prompt" then
    -- description <youtube|udemy> <lesson> <chapters file> <srt file> [summary file], or
    -- prompt <youtube|udemy> <lesson> <srt file>; the course's name in OMV_COURSE.
    local course = os.getenv("OMV_COURSE")
    if course == "" then course = nil end
    if arg[1] == "prompt" then
      io.write(recording.describePrompt(arg[2], { lesson = arg[3], course = course, transcript = recording.srtPlain(readFile(arg[4] or "")) }))
    else
      io.write(recording.description(arg[2], { lesson = arg[3], course = course, chapters = readFile(arg[4] or ""),
        transcript = recording.srtPlain(readFile(arg[5] or "")), summary = arg[6] and readFile(arg[6]) or nil }))
    end
  elseif arg[1] == "course" then
    -- The course's name, description kind and describe with, a line each, from the file.
    local course = recording.parse(readFile(arg[2] or recording.PATH)).course
    print(course.name or "")
    print(course.descriptionFor or "youtube")
    print(course.describeWith or "")
  elseif arg[1] == "check" then
    local list = recording.parse(readFile(arg[2] or recording.PATH))
    for _, problem in ipairs(list.problems) do print(problem) end
    os.exit(#list.problems == 0 and 0 or 1)
  end
end

return recording
