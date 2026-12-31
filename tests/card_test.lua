-- Behavior of the card's page: the count line, status, key footer, icon tones and clearing.
-- Run through card_test.sh with luajit.

local check = dofile(arg[1] .. "/tests/check.lua")
local card = require("card")

local screen = {
  prompt = "Back after 25 min",
  sub = { counts = "2 done · 1 ended", status = "1 needs you", tone = "ask" },
  footer = { { key = "Enter", text = "go to it" }, { key = "⌫", text = "clear row" } },
  clearable = true,
  rows = { { id = "a", icon = "●", tone = "ask", label = "api", hint = "approve" } },
}
local html = card.html(screen)

check.that("should draw the count line under the title", check.contains(html, '<div class=sub>2 done · 1 ended</div>'))
check.that("should draw the status in its tone", check.contains(html, '<span class="status ask">1 needs you</span>'))
check.that("should draw each footer key in a badge", check.contains(html, "<kbd>Enter</kbd>go to it"))
check.that("should drop the body's bottom padding on a card with a footer", check.contains(html, " footed\""))
check.that("should let Hammerspoon read the height the page needs", check.contains(html, "window.omvContentHeight"))
check.that("should draw every footer key", check.contains(html, "<kbd>⌫</kbd>clear row"))
check.that("should give a row its tone", check.contains(html, 'class="row tone-ask"'))
check.that("should draw a muted row's label in the secondary gray when it isn't selected",
  check.contains(html, "\n  .row.tone-muted .label { color: var(--secondary); }"))
check.that("should draw a muted row's label in black when it is selected",
  check.contains(html, "\n  .row.selected.tone-muted .label { color: #000; }"))
check.that("should ask for Backspace to clear on a card that clears", check.contains(html, " data-clear"))
check.that("should send clear with the selected row on Backspace", check.contains(html, 'send("clear", shown[selected]'))

local plain = card.html({ prompt = "System…", rows = { { id = "x", label = "Lock" } } })
check.that("should not ask for clearing on other cards", not check.contains(plain, " data-clear"))
check.that("should leave other cards without a count line", not check.contains(plain, "<div class=sub>"))
check.that("should leave other cards without a footer", not check.contains(plain, "<div class=foot>"))
check.that("should keep a plain row's class", check.contains(plain, 'class="row"'))

local hostile = card.html({ prompt = "x", sub = { counts = "<b>", status = "<i>", tone = "ok" },
  footer = { { key = "<k>", text = "<t>" } }, rows = {} })
check.that("should escape the count line", check.contains(hostile, "<div class=sub>&lt;b&gt;</div>"))
check.that("should escape the status", check.contains(hostile, "&lt;i&gt;</span>"))
check.that("should escape the footer", check.contains(hostile, "<kbd>&lt;k&gt;</kbd>&lt;t&gt;"))
check.that("should refuse a tone that isn't one of the card's",
  not check.contains(card.html({ prompt = "x", rows = { { id = "y", label = "y", tone = 'x" onclick="z' } } }), "onclick"))

-- Step mode, for the display profile editor.
check.that("should mark a card in step mode, so Left and Right step its row",
  check.contains(card.html({ prompt = "Edit dell…", rows = { { id = "layout", label = "Layout" } }, step = true }), " data-step"))
check.that("should leave a card without step mode unmarked, so Right still picks",
  not check.contains(card.html({ prompt = "Pick…", rows = { { id = "a", label = "A" } } }), " data-step"))

check.that("should start the input with the given text when query is set",
  check.contains(card.html({ prompt = "A name…", rows = {}, input = true, query = 'Code "x"' }), 'data-query="Code &quot;x&quot;"'))
check.that("should mark a card that asks for sound matches", card.html({ prompt = "x", rows = {}, sounds = true }):match("<body[^>]*data%-sounds") ~= nil)
check.that("should not ask for sound matches unless asked to", card.html({ prompt = "x", rows = {} }):match("<body[^>]*data%-sounds") == nil)
check.that("should ask for sound matches only from 3 letters", card.html({ prompt = "x", rows = {}, sounds = true }):find("SOUNDS_MIN_LENGTH = 3", 1, true) ~= nil)
check.that("should hand the page the ids found by sound", card.soundsCall("said", { "app:/A.app", "window:7" }) == 'omvSounds("said",["app:/A.app","window:7"]);')

local bigPage = card.big({ rows = {} })
for _, color in ipairs({ "--text: #ffffff", "--secondary: #d4d4d4", "--muted: #7a7a7a", "--border: #8d8d8d", "--fill: #2a2a2a", "--selected: #3a3a3a" }) do
  check.that("should define " .. color .. " when a card is drawn", check.contains(html, color .. ";"))
  check.that("should define " .. color .. " when a big card is drawn", check.contains(bigPage, color .. ";"))
end

check.finish()
