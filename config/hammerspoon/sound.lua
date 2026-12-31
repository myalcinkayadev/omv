-- The Sound card opened from the bar's volume item: a mute switch, the output volume and
-- devices, then the input volume, a live mic level meter and the input devices.
-- Up and Down move through the devices, Enter or a click picks one, Left and Right change
-- the output volume, M mutes, Escape closes.
-- The page sends { type, id }: output / input (id = uid), volume / inputVolume (id = 0-100),
-- mute, close. init.lua feeds the meter by calling omvLevel(0..1).
-- Has no Hammerspoon dependency, so the Lua tests can run it with luajit.

local card = require("card")

local sound = {}

local DASH = "—"
local STEP = 5

sound.WIDTH = 420

-- Card height: the padding and header, each section's label and slider, the meter, each row.
local FRAME_HEIGHT = 44 + 52
local SECTION_HEIGHT = 74
local METER_HEIGHT = 16
local ROW_HEIGHT = 40

local HEADPHONE_NAMES = { "airpods", "headphone", "headset", "beats", "buds" }

local function named(device)
  local name = tostring(device.name or ""):lower()
  for _, word in ipairs(HEADPHONE_NAMES) do
    if name:find(word, 1, true) then return true end
  end
  return false
end

local function bluetooth(device)
  return tostring(device.transport or ""):find("Bluetooth", 1, true) ~= nil
end

-- Whether device { name, transport } is worn: headphones by name, else anything over
-- Bluetooth. Talk-back speaks only into these.
function sound.isHeadphones(device)
  return named(device) or bluetooth(device)
end

-- Headphones by name first, since AirPods and a Bluetooth speaker share a transport.
function sound.icon(device)
  if named(device) then return "󰋋" end
  local transport = device.transport or ""
  if transport == "HDMI" or transport == "DisplayPort" or transport == "Thunderbolt" then return "󰍹" end
  if transport == "AirPlay" then return "󰄘" end
  if bluetooth(device) then return "󰋋" end
  return "󰓃"
end

-- Virtual devices, such as the ones Zoom and Teams add, are left out unless in use.
local function shown(devices)
  local result = {}
  for _, device in ipairs(devices) do
    if device.transport ~= "Virtual" or device.current then result[#result + 1] = device end
  end
  return result
end

-- The output after the current one, in the card's order, back to the first after the last;
-- the first when none is current, and nil when there are none. Option+O switches to it.
function sound.nextOutput(outputs)
  local list = shown(outputs)
  if #list == 0 then return nil end
  for index, device in ipairs(list) do
    if device.current then return list[index % #list + 1] end
  end
  return list[1]
end

-- What the notice says after Option+O: the device's icon and name.
function sound.outputNotice(device)
  return sound.icon(device) .. "  " .. device.name
end

local function percent(volume)
  if not volume then return nil end
  return math.floor(volume + 0.5)
end

local STYLE = [[
  body { padding: 22px 24px; display: block; }
  .head { display: flex; align-items: center; gap: 16px; padding-bottom: 14px; border-bottom: 1px solid var(--fill); }
  .head .icon { font-size: 26px; width: 28px; text-align: center; }
  .head .title { font-size: 18px; }
  .head .sub { color: var(--muted); letter-spacing: 2px; font-size: 13px; margin-top: 4px;
    white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 250px; }
  .switch { margin-left: auto; width: 46px; height: 26px; background: var(--fill); border-radius: 3px; position: relative; cursor: default; }
  .switch i { position: absolute; top: 4px; left: 4px; width: 18px; height: 18px; background: var(--muted); transition: left 0.1s; }
  .switch.on i { left: 24px; background: var(--text); }
  .label { display: flex; justify-content: space-between; color: var(--muted); font-size: 13px; letter-spacing: 1px; margin: 16px 0 10px; }
  .section + .section { border-top: 1px solid var(--fill); }
  input[type=range] { -webkit-appearance: none; width: 100%; height: 4px; border-radius: 2px; margin: 4px 0 10px;
    background: linear-gradient(to right, var(--text) var(--level, 0%), var(--fill) var(--level, 0%)); }
  input[type=range]::-webkit-slider-thumb { -webkit-appearance: none; width: 14px; height: 14px; border-radius: 50%; background: var(--text); }
  input[type=range]:disabled::-webkit-slider-thumb { background: var(--selected); }
  .meter { height: 6px; background: var(--fill); margin: 0 0 10px; }
  .meter i { display: block; height: 6px; width: 0; background: var(--text); transition: width 0.08s linear; }
  .dev { display: flex; align-items: center; height: 40px; padding: 0 12px; color: var(--secondary); cursor: default; }
  .dev .icon { width: 28px; font-size: 16px; }
  .dev .name { flex: 1; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .dev.current { background: var(--fill); color: var(--text); font-weight: bold; }
  .dev.selected { outline: 1px solid var(--border); }
  .none { color: var(--muted); padding: 8px 12px; display: block; }
]]

local SCRIPT = [==[
  const send = (type, id) => window.webkit.messageHandlers.omv.postMessage({ type, id: id === undefined ? "" : String(id) });
  const rows = Array.from(document.querySelectorAll(".dev"));
  const out = document.querySelector(".out"), input = document.querySelector(".in");
  let selected = -1;
  const draw = () => rows.forEach((row, index) => row.classList.toggle("selected", index === selected));
  const showLevel = (slider, value) => {
    slider.closest(".section").querySelector(".pct").textContent = value + "%";
    slider.style.setProperty("--level", value + "%");
  };
  const setOut = (value) => {
    if (out.disabled) return;
    out.value = Math.max(0, Math.min(100, value));
    showLevel(out, out.value);
    send("volume", out.value);
  };
  [[out, "volume"], [input, "inputVolume"]].forEach(([slider, type]) => {
    if (!slider.disabled) slider.style.setProperty("--level", slider.value + "%");
    slider.addEventListener("input", () => showLevel(slider, slider.value));
    slider.addEventListener("change", () => send(type, slider.value));
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape") return send("close");
    if (event.key === "ArrowDown") selected = (selected + 1) % rows.length;
    else if (event.key === "ArrowUp") selected = (selected - 1 + rows.length) % rows.length;
    else if (event.key === "Enter" && rows[selected]) return send(rows[selected].dataset.kind, rows[selected].dataset.id);
    else if (event.key === "ArrowRight") return setOut(Number(out.value) + STEP);
    else if (event.key === "ArrowLeft") return setOut(Number(out.value) - STEP);
    else if (event.key === "m" || event.key === "M") return send("mute");
    else return;
    event.preventDefault();
    draw();
  });
  rows.forEach((row) => row.addEventListener("click", () => send(row.dataset.kind, row.dataset.id)));
  document.querySelector(".switch").addEventListener("click", () => send("mute"));
  const meter = document.querySelector(".meter i");
  window.omvLevel = (level) => { meter.style.width = Math.round(Math.max(0, Math.min(1, level)) * 100) + "%"; };
  // Hammerspoon's update when the volume or mute changes elsewhere, such as from the keys.
  // A slider being dragged keeps the value under the pointer.
  window.omvSound = ({ output, input: inputLevel, muted }) => {
    [[out, output], [input, inputLevel]].forEach(([slider, level]) => {
      if (level === null || slider.disabled || document.activeElement === slider) return;
      slider.value = level;
      showLevel(slider, level);
    });
    document.querySelector(".switch").classList.toggle("on", !muted);
    document.querySelector(".head .icon").textContent = muted ? "󰖁" : "󰕾";
  };
]==]

local function deviceRows(devices, kind, icon, empty)
  if #devices == 0 then return "<div class=none>" .. empty .. "</div>" end
  local rows = {}
  for _, device in ipairs(devices) do
    rows[#rows + 1] = '<div class="dev' .. (device.current and " current" or "") .. '" data-kind="' .. kind
      .. '" data-id="' .. card.escape(device.uid) .. '"><span class=icon>' .. (icon or sound.icon(device))
      .. "</span><span class=name>" .. card.escape(device.name) .. "</span></div>"
  end
  return table.concat(rows)
end

local function slider(class, volume)
  local level = percent(volume)
  return "<input type=range min=0 max=100 class=" .. class .. ' value="' .. (level or 0) .. '"' .. (level and "" or " disabled") .. ">"
end

local function sectionHead(name, volume)
  local level = percent(volume)
  return "<div class=label><span>" .. name .. "</span><span class=pct>" .. (level and (level .. "%") or DASH) .. "</span></div>"
end

local function currentName(devices)
  for _, device in ipairs(devices) do
    if device.current then return device.name end
  end
  return DASH
end

-- state = { outputs, inputs = { { uid, name, transport, current } }, outputVolume, inputVolume, muted }
-- A volume of nil or false means the device takes none.
function sound.html(state)
  local outputs, inputs = shown(state.outputs), shown(state.inputs)
  return "<!doctype html><meta charset=utf-8><style>" .. card.STYLE .. STYLE .. "</style><body>"
    .. "<div class=head><div class=icon>" .. (state.muted and "󰖁" or "󰕾") .. "</div>"
    .. "<div><div class=title>Audio</div><div class=sub>" .. card.escape(currentName(outputs):upper()) .. "</div></div>"
    .. '<div class="switch' .. (state.muted and "" or " on") .. '"><i></i></div></div>'
    .. "<div class=section>" .. sectionHead("OUTPUT", state.outputVolume) .. slider("out", state.outputVolume)
    .. deviceRows(outputs, "output", nil, "No output devices") .. "</div>"
    .. "<div class=section>" .. sectionHead("INPUT", state.inputVolume) .. slider("in", state.inputVolume)
    .. "<div class=meter><i></i></div>"
    .. deviceRows(inputs, "input", "󰍬", "No input devices") .. "</div>"
    .. "<script>const STEP = " .. STEP .. ";" .. SCRIPT .. "</script></body>"
end

-- The JavaScript that brings an open card up to state's volumes and mute.
function sound.update(state)
  local function number(volume) return percent(volume) or "null" end
  return string.format('omvSound({"output":%s,"input":%s,"muted":%s})', number(state.outputVolume),
    number(state.inputVolume), state.muted and "true" or "false")
end

local function uids(devices)
  local found = {}
  for _, device in ipairs(shown(devices)) do found[#found + 1] = device.uid end
  return table.concat(found, "\n")
end

-- Whether both states list the same devices, so the open card can be updated in place.
-- Otherwise it's drawn again, with the new device listed.
function sound.sameDevices(a, b)
  return uids(a.outputs) == uids(b.outputs) and uids(a.inputs) == uids(b.inputs)
end

function sound.height(state)
  local rows = math.max(1, #shown(state.outputs)) + math.max(1, #shown(state.inputs))
  return FRAME_HEIGHT + 2 * SECTION_HEIGHT + METER_HEIGHT + rows * ROW_HEIGHT
end

return sound
