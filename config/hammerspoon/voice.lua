-- Your cloned voice in recordings: fixing a line of a take by typing it, and narrating a take
-- from its notes. This works out what can be worked out without Hammerspoon or ffmpeg: the
-- engines' language codes, how much the new speech is sped up or slowed to fit where the old
-- words were, ffmpeg's filter that lays it over the take, and the text a take's notes cover.
-- clone-voice.sh speaks and mixes.
-- Has no Hammerspoon dependency, so the Lua tests can run it with luajit.

local voice = {}

-- Chatterbox Multilingual's languages, as two-letter codes.
voice.CHATTERBOX = { ar = true, da = true, de = true, el = true, en = true, es = true, fi = true, fr = true, he = true,
  hi = true, it = true, ja = true, ko = true, ms = true, nl = true, no = true, pl = true, pt = true, ru = true, sv = true,
  sw = true, tr = true, zh = true }

-- The furthest new speech is sped up or slowed to fit; past this it's told, and fitted anyway.
voice.NATURAL = { low = 0.85, high = 1.2 }
voice.LIMITS = { low = 0.5, high = 2.0 }

-- tr-TR → tr.
function voice.code(locale)
  return (tostring(locale or "en"):match("^(%a%a)") or "en"):lower()
end

-- Whether engine speaks locale; Chatterbox's list is fixed, ElevenLabs' covers far more.
function voice.speaks(engine, locale)
  if engine == "chatterbox" then return voice.CHATTERBOX[voice.code(locale)] == true end
  return true
end

-- The tempo that fits speech seconds long into gap seconds, and whether it still sounds natural.
function voice.tempo(speech, gap)
  if not speech or not gap or speech <= 0 or gap <= 0 then return 1, true end
  local tempo = speech / gap
  local natural = tempo >= voice.NATURAL.low and tempo <= voice.NATURAL.high
  tempo = math.max(voice.LIMITS.low, math.min(voice.LIMITS.high, tempo))
  -- Speech shorter than the gap isn't stretched past natural: it ends early, in quiet.
  if tempo < 1 then tempo = math.max(tempo, voice.NATURAL.low) end
  return tempo, natural
end

local function seconds(value)
  return string.format("%.3f", value)
end

-- ffmpeg's filter: the take's sound muted from start to finish, with a short fade either side,
-- and the new speech (input 1) at the tempo, placed at start and mixed in. Output [a].
function voice.fixFilter(start, finish, tempo)
  local fade = 0.04
  local delay = math.floor(start * 1000 + 0.5)
  return table.concat({
    "[0:a]volume=enable='between(t," .. seconds(start - fade) .. "," .. seconds(finish + fade) .. ")':volume=0[quiet]",
    "[1:a]aformat=sample_rates=48000:channel_layouts=stereo,atempo=" .. string.format("%.4f", tempo)
      .. ",afade=t=in:d=" .. fade .. ",adelay=" .. delay .. "|" .. delay .. "[said]",
    "[quiet][said]amix=inputs=2:duration=first:normalize=0[a]",
  }, ";")
end

-- The text of a take's notes: the steps from where it began to where it was kept, headings
-- left out, one paragraph.
function voice.takeText(steps, from, to)
  local words = {}
  for index = math.max(1, from or 1), math.min(#steps, to or #steps) do
    if not steps[index].heading then words[#words + 1] = steps[index].text end
  end
  return table.concat(words, " ")
end

-- The transcript's segments as card rows: "00:12 what was said".
function voice.rows(segments, clock)
  local rows = {}
  for index, segment in ipairs(segments or {}) do
    rows[#rows + 1] = { id = tostring(index), label = segment.text, hint = clock(segment.start) }
  end
  return rows
end

return voice
