-- The calendar card opened by clicking the clock. Weeks start on Monday and carry their
-- ISO week number, and every month shows six of them. Left and Right change month, T returns to today, Escape closes.
-- Today's events from agenda.lua are listed under the footer, then the world clocks from clocks.lua.
-- Keys reach init.lua through the "omv" message handler as { type, id }.
-- Has no Hammerspoon dependency, so the Lua tests can run it with luajit.

local card = require("card")
local agenda = require("agenda")
local clocks = require("clocks")

local calendar = {}

local DAY_SECONDS = 24 * 60 * 60

-- The card's height without events, and what each listed line adds.
local HEIGHT = 384
local AGENDA_PADDING = 10
local EVENT_HEIGHT = 22

-- Noon keeps daylight-saving changes from moving a date to the day before.
local function timeOf(year, month, day)
  return os.time({ year = year, month = month, day = day, hour = 12 })
end

-- os.date's wday counts from Sunday = 1. This returns Monday = 1 through Sunday = 7.
local function weekdayOf(time)
  return (os.date("*t", time).wday + 5) % 7 + 1
end

function calendar.shift(year, month, delta)
  local index = year * 12 + (month - 1) + delta
  return math.floor(index / 12), index % 12 + 1
end

function calendar.month(year, month, today)
  local first = timeOf(year, month, 1)
  local start = first - (weekdayOf(first) - 1) * DAY_SECONDS
  local weeks = {}
  local time = start
  -- Always six weeks, so the card keeps one size while you move between months.
  for _ = 1, 6 do
    local week = { week = tonumber(os.date("%V", time)), days = {} }
    for column = 1, 7 do
      local date = os.date("*t", time)
      week.days[column] = {
        day = date.day,
        inMonth = date.month == month,
        weekend = column >= 6,
        today = date.year == today.year and date.month == today.month and date.day == today.day,
      }
      time = time + DAY_SECONDS
    end
    weeks[#weeks + 1] = week
  end
  return { title = os.date("%B %Y", first), weeks = weeks }
end

local STYLE = [[
  body { padding: 16px 18px; }
  .head { display: flex; justify-content: space-between; align-items: baseline; padding: 2px 4px 14px; }
  .title { font-size: 17px; }
  .nav span { color: var(--muted); padding: 0 6px; cursor: default; }
  .nav span:hover { color: var(--text); }
  table { border-collapse: separate; border-spacing: 4px; width: 100%; font-family: "JetBrainsMono Nerd Font Mono", monospace; }
  th { color: var(--muted); font-weight: normal; font-size: 13px; height: 24px; text-align: center; }
  th.week, td.week { color: var(--muted); font-size: 12px; width: 26px; }
  td { text-align: center; height: 34px; border-radius: 4px; color: var(--text); }
  td.out { color: var(--selected); }
  td.weekend { color: var(--secondary); }
  td.today { background: var(--text); color: #000; }
  .foot { border-top: 1px solid var(--fill); margin-top: 10px; padding: 10px 4px 0; color: var(--muted);
    display: flex; justify-content: space-between; font-size: 13px; }
  .foot b { color: var(--text); font-weight: normal; }
  .agenda { padding: 10px 4px 0; font-size: 13px; }
  .event { display: flex; height: 22px; align-items: center; color: var(--secondary); }
  .event .time { width: 68px; color: var(--muted); flex: none; }
  .event .what { flex: 1; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .event.past, .event.past .time { color: var(--muted); }
  .event.current .what, .event.current .time { color: var(--text); }
  .agenda .note { color: var(--muted); height: 22px; line-height: 22px; }
  .clocks { padding: 10px 4px 0; font-size: 13px; }
  .clocks .label { color: var(--muted); height: 22px; line-height: 22px; }
  .clock { display: flex; height: 22px; align-items: center; color: var(--secondary); }
  .clock .name { flex: 1; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .clock .time { flex: none; color: var(--text); padding-left: 8px; }
  .clock .diff { flex: none; width: 64px; text-align: right; color: var(--muted); }
]]

local SCRIPT = [[
  const send = (type, id) => window.webkit.messageHandlers.omv.postMessage({ type, id: id || "" });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape") send("close");
    else if (event.key === "ArrowLeft") send("shift", "-1");
    else if (event.key === "ArrowRight") send("shift", "1");
    else if (event.key === "t" || event.key === "T") send("today");
  });
  document.querySelector(".prev").addEventListener("click", () => send("shift", "-1"));
  document.querySelector(".next").addEventListener("click", () => send("shift", "1"));
]]

local WEEKDAYS = { "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" }

local function dayCell(day)
  local classes = {}
  if day.today then
    classes[1] = "today"
  elseif not day.inMonth then
    classes[1] = "out"
  elseif day.weekend then
    classes[1] = "weekend"
  end
  return "<td class=\"" .. table.concat(classes, " ") .. "\">" .. day.day .. "</td>"
end

local function grid(model)
  local header = { "<tr><th class=week>wk</th>" }
  for _, name in ipairs(WEEKDAYS) do header[#header + 1] = "<th>" .. name .. "</th>" end
  local rows = { table.concat(header) .. "</tr>" }
  for _, week in ipairs(model.weeks) do
    local cells = { "<tr><td class=week>" .. week.week .. "</td>" }
    for _, day in ipairs(week.days) do cells[#cells + 1] = dayCell(day) end
    rows[#rows + 1] = table.concat(cells) .. "</tr>"
  end
  return "<table>" .. table.concat(rows) .. "</table>"
end

-- Lines under the footer: one per event, one for "+N more", or one note when there are none.
-- Nothing while the events haven't been read yet.
local function agendaLines(day, now)
  if not day then return {} end
  if day.denied then
    return { "<div class=note>Allow Calendar access for omv agenda in System Settings</div>" }
  end
  local rows, more = agenda.rows(day, now)
  if #rows == 0 then return { "<div class=note>No events today</div>" } end
  local lines = {}
  for index, row in ipairs(rows) do
    local class = row.past and "event past" or (row.current and "event current" or "event")
    lines[index] = '<div class="' .. class .. '"><span class=time>' .. card.escape(row.time) .. "</span>"
      .. "<span class=what>" .. card.escape(row.title) .. "</span></div>"
  end
  if more > 0 then lines[#lines + 1] = "<div class=note>+" .. more .. " more</div>" end
  return lines
end

-- day is agenda.decode's result, or nil before it is known. now is the current time.
-- clockList is clocks.parse's result, or nil without world clocks.
function calendar.height(day, now, clockList)
  local count = #agendaLines(day, now)
  local events = count == 0 and 0 or AGENDA_PADDING + count * EVENT_HEIGHT
  return HEIGHT + events + clocks.height(clockList)
end

function calendar.html(model, today, day, clock, clockList)
  local now = timeOf(today.year, today.month, today.day)
  local lines = agendaLines(day, clock or os.time())
  return "<!doctype html><meta charset=utf-8><style>" .. card.STYLE .. STYLE .. "</style><body>"
    .. "<div class=head><span class=title>" .. card.escape(model.title) .. "</span>"
    .. "<span class=nav><span class=prev>‹</span><span class=next>›</span></span></div>"
    .. grid(model)
    .. "<div class=foot><span><b>" .. os.date("%A", now) .. "</b>, " .. tonumber(os.date("%d", now)) .. " " .. os.date("%B", now) .. "</span>"
    .. "<span>week " .. tonumber(os.date("%V", now)) .. "</span></div>"
    .. (#lines > 0 and ("<div class=agenda>" .. table.concat(lines) .. "</div>") or "")
    .. clocks.html(clockList)
    .. "<script>" .. SCRIPT .. "</script></body>"
end

return calendar
