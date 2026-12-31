# Named Grays Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every card draws its grays from six named colors instead of 15 literal ones.

**Architecture:** `card.PALETTE` in `card.lua` is a `:root` block of CSS variables. `card.STYLE`, the big card's style and Lyrics each start with it, so every page defines the names. `theme.recolor` already rewrites hex values inside `<style>`, so themes work through the palette with no change to `theme.lua`.

**Tech Stack:** Lua (Hammerspoon, tested with `luajit`), CSS in a WebKit view, Python `unittest` for the contract test.

**Spec:** `docs/superpowers/specs/2026-12-31-ui-refresh-design.md`, part 1

## Changes to the design

Measuring the design's table against real themes changed three things. Task 1 updates the design to match.

1. **`--secondary` is `#d4d4d4`, not `#d0d0d0`.** On Catppuccin Latte `#d0d0d0` has a contrast of 4.499:1, and an existing Lyrics test asks for 4.5:1. `#d4d4d4` has 4.7:1 and is what Lyrics uses today.
2. **`#9a9a9a` (row hints, weekend days) becomes `--secondary`, not `--muted`.** A theme swaps `--muted` for its own muted color, which would drop hints from 3.8:1 to 1.9:1 on Tokyo Night. To keep labels brighter than hints, a row's own text becomes `--text`, as compact lists already have it.
3. **Weather's charts join in.** Their colors are SVG attributes outside `<style>`, so themes skip them today: on a light theme the lines stay white. Using the names fixes that.

## Global Constraints

- The palette, exactly: `--text: #ffffff`, `--secondary: #d4d4d4`, `--muted: #7a7a7a`, `--border: #8d8d8d`, `--fill: #2a2a2a`, `--selected: #3a3a3a`.
- Every literal gray becomes a name by this table:

  | Today | Name |
  |---|---|
  | `#fff` `#ffffff` `#e6e6e6` | `var(--text)` |
  | `#d4d4d4` `#d0d0d0` `#bdbdbd` `#bbbbbb` `#a6a6a6` `#9a9a9a` | `var(--secondary)` |
  | `#7a7a7a` `#5a5a5a`, `#4a4a4a` as text | `var(--muted)` |
  | `#8d8d8d` | `var(--border)` |
  | `#2a2a2a` `#1a1a1a`, `#333` in `lyrics.lua` | `var(--fill)` |
  | `#3a3a3a`, `#333333` in `card.lua`, `#333` in `agents.lua` and `panel.lua`, `#4a4a4a` in `sound.lua` | `var(--selected)` |

- Black (`#000`) stays literal: it is the background, and text on a white row. Yellow, green, red and `#d97757` stay.
- `theme.lua`, the bar's shell colors and `shell.lua`'s alert colors are not touched.
- Work in the `ui-refresh` worktree. The main clone is this Mac's live setup.
- Commits carry no `Co-Authored-By` or session trailer. Nothing is pushed.

## Review Focus

1. The Sound card already sets its own `--fill` (the slider's percentage), which would hide the palette's: the slider's track disappears. Task 4 renames it and tests that no card reuses a palette name.
2. A misspelled name draws in the wrong color without an error. Task 4 tests that every name a card uses is defined.
3. The big card and Lyrics don't include `card.STYLE`, so their names would be undefined. Tasks 1 and 2 test each page.
4. Weather's charts on a light theme. Task 3.
5. Lyrics with no cover color must still take the theme's accent once `--accent` points to `--border`. Task 2.

---

### Task 1: The palette and the shared card

**Files:**
- Modify: `config/hammerspoon/card.lua:26-93` (`card.STYLE`), `:545-567` (`BIG_STYLE`)
- Modify: `docs/superpowers/specs/2026-12-31-ui-refresh-design.md` (part 1's table)
- Test: `tests/card_test.lua`, `tests/theme_test.lua`

**Interfaces:**
- Produces: `card.PALETTE`, a string holding `:root { --text: #ffffff; … }`, written as `card.PALETTE = [[ … ]]` (Task 4 finds it by that form). `card.STYLE` starts with it.

- [ ] **Step 1: Write the failing tests**

In `tests/card_test.lua`:

```lua
local bigPage = card.big({ rows = {} })
for _, color in ipairs({ "--text: #ffffff", "--secondary: #d4d4d4", "--muted: #7a7a7a", "--border: #8d8d8d", "--fill: #2a2a2a", "--selected: #3a3a3a" }) do
  check.that("should define " .. color .. " when a card is drawn", check.contains(html, color .. ";"))
  check.that("should define " .. color .. " when a big card is drawn", check.contains(bigPage, color .. ";"))
end
```

In `tests/theme_test.lua`, after `tokyo`:

```lua
local palette = theme.recolor("<style>" .. require("card").PALETTE .. "</style>", tokyo)
check.that("should recolor the palette when a theme is applied", check.contains(palette, "--text: " .. tokyo.fg))
check.that("should map --muted to the theme's muted colour when a theme is applied", check.contains(palette, "--muted: " .. tokyo.muted))
check.that("should map --border to the theme's accent when a theme is applied", check.contains(palette, "--border: " .. tokyo.accent))
```

- [ ] **Step 2: Run them.** `bash tests/card_test.sh; bash tests/theme_test.sh`. Expected: 12 `FAIL` lines in the first; the second stops on a nil `PALETTE`.
- [ ] **Step 3: Add `card.PALETTE`** and start `card.STYLE` and `BIG_STYLE` with it. Replace both styles' grays by the table, with one exception: `.row` in `card.STYLE` (line 39) becomes `var(--text)`. Delete the two `body.compact` label rules at lines 55 and 56, which then repeat `.row` and `.row.selected`.
- [ ] **Step 4: Run them again.** Expected: no `FAIL`.
- [ ] **Step 5: Update the design's table** with the three changes above.
- [ ] **Step 6: Commit** the design and this plan as `docs: plan the named grays`, then the code as `refactor: name the shared card's grays`.

### Task 2: Lyrics

**Files:**
- Modify: `config/hammerspoon/lyrics.lua:298-355` (`STYLE`)
- Test: `tests/lyrics_test.lua:147-155`

**Interfaces:**
- Consumes: `card.PALETTE` from Task 1.

The spec changed what the page's CSS holds, so two checks here change how they read it, not what they ask: `rule` resolves a name, and the accent check goes through `rule`.

- [ ] **Step 1: Change the helper and add the test.** Move `rule` above the accent check, and replace that check's `check.contains`:

```lua
local function escaped(text) return (text:gsub("%p", "%%%0")) end
-- What a rule in the page's style sets, with the palette's names resolved.
local function rule(html, selector, property)
  local value = html:match(escaped(selector) .. " {[^}]*" .. escaped(property) .. ": ([^;}]+)")
  local name = value and value:match("^var%((%-%-%a+)%)$")
  return name and rule(html, ":root", name) or value
end

check.that("should use the theme's accent when the cover gives none",
  rule(theme.recolor(covered, latte), "body", "--accent") == "#1e66f5")
check.that("should define the palette when Lyrics is drawn", rule(covered, ":root", "--secondary") == "#d4d4d4")
```

- [ ] **Step 2: Run** `bash tests/lyrics_test.sh`. Expected: one `FAIL`, "should define the palette when Lyrics is drawn".
- [ ] **Step 3: Require `card`, start `STYLE` with `card.PALETTE`,** and replace its grays by the table. `--accent` becomes `var(--border)`. The `"#ffffff"` in `lyrics.accent` is arithmetic, not CSS, and stays.
- [ ] **Step 4: Run it again.** Expected: no `FAIL`, including the three `.artist` and three `.times` contrast checks.
- [ ] **Step 5: Commit** `refactor: name the grays in Lyrics`.

### Task 3: Weather

**Files:**
- Modify: `config/hammerspoon/weather.lua:314-389`, `:394-448` (`STYLE`), `:507-512`
- Test: `tests/weather_test.lua`

- [ ] **Step 1: Write the failing test**

```lua
local theme = require("theme")
local latte = theme.tokens({ background = "#eff1f5", foreground = "#4c4f69", accent = "#1e66f5", muted = "#acb0be" })
check.that("should leave no chart colour behind when a theme is applied",
  not theme.recolor(weather.html(reading, "Ankara"), latte):find('="#%x'))
```

- [ ] **Step 2: Run** `bash tests/weather_test.sh`. Expected: that one `FAIL`.
- [ ] **Step 3: Replace the grays** in the style and in the SVG attributes by the table, as in `stroke="var(--text)"`. A `var()` in an SVG attribute works in macOS's WebKit; I rendered one to check.
- [ ] **Step 4: Run it again.** Expected: no `FAIL`.
- [ ] **Step 5: Commit** `fix: color the weather charts by theme`.

### Task 4: The other cards, and the contract

**Files:**
- Modify: `config/hammerspoon/agents.lua:261-294`, `calendar.lua:58-86`, `notepad.lua:14-33`, `panel.lua:13-48`, `sound.lua:84-127`
- Test: `tests/config_contract_test.py`

**Interfaces:**
- Consumes: `card.PALETTE = [[ … ]]` from Task 1.

- [ ] **Step 1: Write the failing tests.** Module level:

```python
PALETTE = re.compile(r"card\.PALETTE = \[\[(.*?)\]\]", re.S)
# A gray by value. A Lua fallback such as `or "#ffffff"` is arithmetic, not a page's color.
GRAY = re.compile(r'(?<! or ")#(?:([0-9a-fA-F])\1\1|([0-9a-fA-F]{2})\2\2)(?![0-9a-zA-Z_])')


def card_sources() -> dict[str, str]:
    """Every Hammerspoon file that can draw a card, without the palette. theme.lua maps colors by value."""
    folder = HAMMERSPOON.parent
    files = [path for path in sorted(folder.rglob("*")) if path.suffix in (".lua", ".js") and path.name != "theme.lua"]
    return {str(path.relative_to(folder)): PALETTE.sub("", path.read_text(encoding="utf-8")) for path in files}


def palette_names() -> set[str]:
    card = (HAMMERSPOON.parent / "card.lua").read_text(encoding="utf-8")
    return set(re.findall(r"(--[\w-]+):", PALETTE.search(card).group(1)))


def gray_literals(source: str) -> list[str]:
    """Black is allowed: it is the background."""
    return [match.group(0) for match in GRAY.finditer(source) if match.group(0).strip("#0")]


def own_names(source: str) -> set[str]:
    return set(re.findall(r'(--[\w-]+)(?::|", )', source))
```

In `ConfigContract`:

```python
    def test_should_find_a_gray_when_a_card_writes_one_by_value(self) -> None:
        self.assertEqual(gray_literals('.a { color: #777; } <path fill="#fff"/> #000 #d97757'), ["#777", "#fff"])

    def test_should_use_the_palette_when_a_card_draws_a_gray(self) -> None:
        grays = {name: gray_literals(source) for name, source in card_sources().items()}
        self.assertEqual({name: found for name, found in grays.items() if found}, {}, "use a name from card.PALETTE")

    def test_should_define_every_name_when_a_card_uses_one(self) -> None:
        for name, source in card_sources().items():
            with self.subTest(name):
                used = set(re.findall(r"var\((--[\w-]+)", source))
                self.assertEqual(used - palette_names() - own_names(source), set())

    def test_should_keep_palette_names_free_when_a_card_sets_its_own(self) -> None:
        for name, source in card_sources().items():
            with self.subTest(name):
                self.assertEqual(own_names(source) & palette_names(), set())
```

- [ ] **Step 2: Run** `python3 tests/config_contract_test.py`. Expected: 2 failures. The palette test lists `agents.lua`, `calendar.lua`, `notepad.lua`, `panel.lua` and `sound.lua`, and nothing else; the last test names `sound.lua`.
- [ ] **Step 3: Replace the five files' grays** by the table. In `sound.lua`, rename the slider's own `--fill` to `--level` (lines 97, 118 and 127).
- [ ] **Step 4: Run it again.** Expected: `OK`.
- [ ] **Step 5: Run everything.** `bash tests/run.sh`. Expected: exit 0.
- [ ] **Step 6: Look at the cards.** Draw the card, big card, calendar, sound, agents, weather and Lyrics pages with `luajit` from `main` and from this branch, on Vantablack and Latte, and render them with `qlmanage -t`. Expected: only the changes this plan names. This doesn't touch the running Hammerspoon.
- [ ] **Step 7: Commit** `refactor: name the grays in every card`.
