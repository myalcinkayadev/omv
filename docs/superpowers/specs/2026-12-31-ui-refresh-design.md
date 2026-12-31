# UI refresh: one agents card, a readable key list, fewer grays

**Why:** two cards list the same agents in different looks, and neither can answer an
approval, so every "may I run this?" costs a trip to a terminal. The key list spells out
`Option+Shift+4 / Num 4` and cuts off about 25 labels to make room. The cards use 15 grays
besides black and white, several of them nearly the same.

Four parts, each its own branch and pull request, in this order. Each is useful alone.

1. Named grays (the other parts use the names)
2. Key list
3. One agents card
4. Approvals in that card, behind a flag that starts off

## 1. Named grays

`card.lua` gets one palette of CSS variables, and every card uses the names:

| Name | Color | For | Replaces |
|---|---|---|---|
| `--text` | `#ffffff` | main text, a row's label, the selected row's fill | `#e6e6e6` |
| `--secondary` | `#d4d4d4` | row hints, key names, weekend days | `#d0d0d0` `#bbbbbb` `#bdbdbd` `#a6a6a6` `#9a9a9a` |
| `--muted` | `#7a7a7a` | card footers, past events | `#5a5a5a`, `#4a4a4a` as text |
| `--border` | `#8d8d8d` | card border, group names | |
| `--fill` | `#2a2a2a` | dividers, meter tracks, buttons | `#1a1a1a`, `#333333` as a track |
| `--selected` | `#3a3a3a` | selected button, text on a white row | `#333333`, `#4a4a4a` as a fill |

`#7a7a7a` and `#8d8d8d` look close but both stay: a theme turns the first into its muted
color and the second into its accent. Themes keep working unchanged, since they recolor the
hex values in `<style>` blocks, and the palette is one. Lyrics doesn't use the shared card
style, so it includes the palette itself. Yellow, green and red stay as they are.

`--secondary` is `#d4d4d4` because `#d0d0d0` misses 4.5:1 on Catppuccin Latte, by 0.001. Row
hints use it, not `--muted`, because a theme's own muted color would leave them at 1.9:1 on
Tokyo Night. Weather's charts use the names too: their colors are SVG attributes outside
`<style>`, which themes skip.

Past events and week numbers in the calendar become easier to read: their contrast on
black goes from 2.4:1 to 4.9:1.

## 2. Key list

- **Symbols:** `⌥⇧4` instead of `Option+Shift+4`. Esc, Tab and Space stay words. The palette
  shows the same symbols, since it lists the same keys.
- **Numpad keys** leave the list; typing "num" still finds them.
- **Folded rows:** four families become one row each.

```
WORKSPACES                          WINDOWS
Go to workspace 1 to 7   ⌥1…7      Focus a window   ⌥H J K L
Send window to 1 to 7   ⌥⇧1…7      Move a window   ⌥⇧H J K L
```

- **Typing unfolds them.** With text typed, the single rows show and are found as today:
  "go to 4", Enter. Enter on a folded row types its words for you, so its single rows show.
- **Search still knows the words:** "shift" and "option" find the keys written as symbols.

On the built-in 1512 x 950 screen the list is 91 lines in 4 columns of 368 points. Folding
workspaces alone gives 79 lines, still 4 columns. Folding the direction keys too gives 73,
which fits 3 columns of 490. That's why both are folded. A label that still doesn't fit gets
shorter words, such as "This window: keep its app on this workspace, or move it".

## 3. One agents card

Replaces the Agents card and the inbox. Built from the shared card's rows, so typing filters
it and the arrow keys work as everywhere else.

```
Agents█                                      Max · 1 needs you
Session ███░░░░ 2h 14m            Weekly ████░░░ 3d 5h

NEEDS YOU
● api      asks                                        1 min
WORKING
  omv                                                  3 min
DONE
✓ web      codex                                      18 min
WHILE AWAY
  notes    ended                                      25 min
BACKGROUND
  docs     running                                     2 h
START
  New session…
  Continue the last session
  Resume a session…

Enter go to it   ⌫ clear or remove   Esc close
```

- **Empty groups are left out.**
- **The three buttons become rows** under Start, so "new" and Enter starts a session.
- **⌫** clears a While away row, as now. On a Background row it opens today's confirm card,
  with Cancel selected. It replaces both `x` and the × that shows on hover.
- **Where it opens:** under Claude's item when that is clicked, centered from the keyboard,
  the pill or an unlock. Same page and width (720), sized to its rows.
- **Option+Shift+A** still goes straight to the terminal when one agent waits and there's
  nothing else to decide. It opens the card when several wait, when a break left something,
  or when the one waiting has an approval you can answer. With nobody waiting it now opens
  the card too, instead of the alert "No agent is waiting".
- **While open, it keeps up:** a change redraws it and keeps the selected row by its id.

The bar's pill and usage item don't change.

## 4. Approvals

```
NEEDS YOU
● api      Bash                                        1 min
  command      git push origin main
  description  Push the release commit

Enter go to it   ⌘Enter allow once   ⌘D deny   Esc close
```

**Rules**

- The whole request is shown, every field, wrapped. If it's longer than 12 lines, the row
  offers only "go to it". Invisible and control characters show as codes, such as `\u202e`.
- With an approval waiting, the card opens with nothing selected: ↓ first, then ⌘Enter.
- An answer carries the id of the request on screen, so a redraw can't switch it for another.
- "Allow once" is the only yes. The card never saves a permission rule, and Claude Code's
  own deny rules still win.
- Questions and plans (`AskUserQuestion`, `ExitPlanMode`) are never answered here.

**How it works.** Claude Code runs a `PermissionRequest` hook before it asks you, and the
hook may answer. A new script, `claude-approve.sh`, does this:

1. With the flag off, Hammerspoon not running, or the session outside Ghostty or in tmux,
   it exits at once and the terminal asks as today.
2. Otherwise it saves the request in `~/.local/state/omv/approvals/`, readable only by you,
   and waits on a pipe. Nothing polls.
3. Hammerspoon must accept it within 2 seconds, or the script exits and the terminal asks.
4. Hammerspoon passes at once if you're looking at that terminal, and later as soon as you
   go to it. The terminal then asks as today.
5. Allow or deny goes through the pipe, and the script prints it for Claude Code.
6. After 10 minutes it gives up and the terminal asks.

The request's file is deleted however this ends; Hammerspoon removes any left by a killed
script. The command is never logged or put in a notification.

**Off by default:** `omv flags agent-approvals on`. Existing installs need a migration for
the new script and hook entry, and `omv doctor` checks both.

### Not known yet

Claude Code's docs don't say whether the terminal shows its own prompt while the hook waits.
The design doesn't depend on it: step 4 releases the prompt when you get there. If the prompt
is held back, it can come up to 5 seconds late after you switch splits inside a Ghostty
window, because that's how often omv looks. The first task of this part is a throwaway test
that answers this. If the prompt stays usable, the Ghostty-only limit in step 1 can go.

## Approaches

**Agents card**
- **A. One card built from the shared rows (picked):** filtering, themes and keys come free.
  Costs the hover × and the button strip.
- B. Add the inbox's groups to the Agents page: keeps its look, and keeps a second set of
  row and key code.
- C. Keep two cards, styled alike: least work, and still two places to look.

**Approvals**
- **A. A hook that waits for the card (picked):** answers exactly the request shown.
- B. Type the answer into the terminal: works for any agent, but can answer the wrong prompt.
- C. Save an allow rule from the card: no waiting, but it lasts, and one key shouldn't do that.

**Key list**
- **A. Fold, and unfold while typing (picked):** every shortcut can still be run.
- B. Fold, and ask for a number: one more step and one more screen.
- C. Symbols only: simplest, and still 4 columns.

**Grays**
- **A. CSS variables in the shared style (picked):** the names show in the page's own code.
- B. Lua constants joined into each style: the same result, harder to read.

## Test plan

All with luajit or bash, stubs and a temporary `HOME`; no real clock, network or Claude.

**Grays** (`card_test`, `theme_test`, `config_contract_test`)
- should define all six names when a card is drawn
- should recolor the palette when a theme is applied
- should map muted and border to the theme's muted and accent when a theme is applied
- should fail when a card file writes a gray that isn't in the palette

**Key list** (`keymap_test`)
- should show `⌥⇧4` when a key is Option+Shift+4
- should leave the numpad key out when a command also has a main key
- should show the numpad key when a command has no other
- should fold a family when nothing is typed
- should show the single rows when text is typed
- should keep a family unfolded when its keys use different modifiers, as your own binding may
- should find a row when its modifier is typed as a word
- should show no key when a launcher has none
- should fit 3 columns when the screen is 1512 x 950

**Agents card** (`agents_test`, `digest_test`, `card_test`)
- should list groups in the order above when all have rows
- should leave out a group when it's empty
- should show the usage bars empty when the usage file is missing
- should offer only Start when no session is live
- should ask first when ⌫ is pressed on a background row
- should ignore ⌫ when the row can't be cleared
- should jump when one finished agent waits
- should open the card when the only one waiting has an approval
- should open the card when nobody waits
- should keep the selected row when a redraw moves it
- should select nothing when the selected row is gone after a redraw

**Approvals, the card** (`approvals_test`, new)
- should show every field when a request has several
- should offer only "go to it" when a request is over 12 lines
- should offer only "go to it" when the tool is a question or a plan
- should show codes when a command holds invisible characters
- should escape HTML when a command contains it
- should select nothing when an approval waits
- should ignore an answer when its request is gone
- should ignore a request file when it can't be read as JSON

**Approvals, the script** (`claude_approve_test`, new)
- should print allow when the card allows
- should print deny when the card denies
- should print nothing when the flag is off
- should print nothing when Hammerspoon isn't running
- should print nothing when the session is in tmux
- should print nothing when nobody accepts in time
- should print nothing when time runs out after it's accepted
- should print nothing when the answer isn't one it knows
- should delete the request when it's answered
- should delete the request when it's stopped
- should save the request readable only by you when it starts

**Hooks** (`claude_hooks_test`)
- should add the approval hook when hooks are added
- should leave your own `PermissionRequest` hooks when ours are removed

By hand: each card in Vantablack and in Catppuccin Latte, and one real approval each way.
AeroSpace and SketchyBar aren't installed on this Mac, so the click on the bar can't be
tried here.

## Risks

- **A wrong yes runs a command.** The rules in part 4 are there for this, and it's why the
  flag starts off.
- **A stuck Hammerspoon could hold a prompt back.** Before it accepts, for 2 seconds; after,
  for up to 10 minutes. Esc in the terminal should still stop Claude; the test checks it.
- **Muscle memory:** `x` no longer removes a background session, and the key list looks new.
- **Screenshots and README** need updating for the Agents card, the inbox and the key list.

## Non-goals

"Always allow", editing a command before allowing it, approvals for Codex, OpenCode or pi,
new usage numbers, and any change to the bar.

## Left to the builder

File names, how the pipe is written without blocking Hammerspoon (it must not be opened from
its main thread), the exact short labels, and how the usage bars fit the shared card.
