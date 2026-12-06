-- The recording notes strip's text: a lesson's Markdown as steps to read one at a time.
-- Headings are steps of their own, so a chapter mark can take the heading's name; a paragraph
-- becomes one step per sentence, short enough to read at a glance under the camera.
-- Has no Hammerspoon dependency, so the Lua tests can run it with luajit.

local recnotes = {}

local function trim(text)
  return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Markdown's marks taken off: emphasis, code ticks, links' targets, list and quote marks.
function recnotes.plain(text)
  text = trim(text)
  text = text:gsub("^>%s*", ""):gsub("^[-*+]%s+%[[ xX]%]%s+", ""):gsub("^[-*+]%s+", ""):gsub("^%d+[.)]%s+", "")
  text = text:gsub("%[([^%]]+)%]%([^)]*%)", "%1")
  text = text:gsub("%*%*(.-)%*%*", "%1"):gsub("__(.-)__", "%1"):gsub("%*(.-)%*", "%1"):gsub("`([^`]*)`", "%1")
  return trim(text)
end

-- A paragraph's sentences: split after . ! ? followed by a space and a capital or digit.
function recnotes.sentences(text)
  local found, start = {}, 1
  text = trim(text)
  while true do
    local at = text:find("[%.!?]%s+[%u%d\"'(]", start)
    if not at then break end
    found[#found + 1] = trim(text:sub(start, at))
    start = at + 1
  end
  local rest = trim(text:sub(start))
  if rest ~= "" then found[#found + 1] = rest end
  return found
end

-- The steps of a Markdown text: { { text, heading = level or nil } }. Front matter, code
-- blocks, HTML comments and blank lines are left out; a list item is a step of its own.
function recnotes.parse(text)
  local steps, paragraph = {}, {}
  local inCode, inComment, inFront = false, false, false
  local function flush()
    if #paragraph == 0 then return end
    for _, sentence in ipairs(recnotes.sentences(table.concat(paragraph, " "))) do
      steps[#steps + 1] = { text = sentence }
    end
    paragraph = {}
  end
  local number = 0
  for line in (tostring(text or "") .. "\n"):gmatch("([^\n]*)\n") do
    number = number + 1
    local plainLine = trim(line)
    if number == 1 and plainLine == "---" then inFront = true
    elseif inFront then if plainLine == "---" then inFront = false end
    elseif plainLine:match("^```") or plainLine:match("^~~~") then flush(); inCode = not inCode
    elseif inCode then -- skipped
    elseif inComment or plainLine:match("^<!%-%-") then
      flush()
      inComment = not plainLine:match("%-%->%s*$")
    elseif plainLine == "" then flush()
    else
      local hashes, heading = plainLine:match("^(#+)%s+(.*)$")
      if hashes then
        flush()
        steps[#steps + 1] = { text = recnotes.plain(heading), heading = #hashes }
      elseif plainLine:match("^[-*+]%s") or plainLine:match("^%d+[.)]%s") then
        flush()
        paragraph[1] = recnotes.plain(plainLine)
        flush()
      else
        paragraph[#paragraph + 1] = recnotes.plain(plainLine)
      end
    end
  end
  flush()
  return steps
end

-- The heading the step at index is under, or nil.
function recnotes.headingAt(steps, index)
  for at = math.min(index or 1, #steps), 1, -1 do
    if steps[at].heading then return steps[at].text end
  end
  return nil
end

-- The steps to show: the current one first, then the next ones, count in all.
function recnotes.window(steps, index, count)
  local shown = {}
  for at = index, math.min(#steps, index + count - 1) do shown[#shown + 1] = steps[at] end
  return shown
end

-- index kept inside the steps.
function recnotes.clamp(steps, index)
  if #steps == 0 then return 1 end
  return math.max(1, math.min(#steps, index))
end

return recnotes
