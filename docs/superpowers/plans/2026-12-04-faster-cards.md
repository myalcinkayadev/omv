# Faster cards: research and plan

Written on 2026-12-04, after "the webview feels sluggish", and the questions it raised:
whether to rebuild the cards with GPUI, rewrite omv in Rust, or use Spaceman. Nothing here has
been measured on a Mac yet: the first task measures, and every later task depends on what it
finds.

## Decision

Keep omv's stack. Make the cards fast where they are, in four steps, and decide on a native
card only after measuring:

1. **Measure** the time from the key to the card's first paint, step by step.
2. **Open faster**: show the card before AeroSpace answers, keep the app list in memory, and
   recolor the theme once rather than on every open.
3. **Keep one page loaded**: send each card to a page that is already loaded, instead of
   loading a whole new page each time.
4. **Leave focus where it is**: try a card that takes typing without making Hammerspoon the
   active app.

If the palette is still over the targets below after that, build a native card helper in
Swift, the way omv already builds the lyrics window. GPUI could be prototyped then, behind
the same interface, but not before.

Don't rewrite omv in Rust, don't adopt GPUI or Spaceman now, and don't move to Hammerspoon 2
yet. The research below gives the reasons.

## Targets

Proposed; to be adjusted once step 1 has numbers.

| What | p50 | p95 |
|---|---|---|
| Option+Space to the palette's first paint | 50 ms | 100 ms |
| A bar click to its card's first paint | 80 ms | 150 ms |
| A typed letter to the palette's filtered rows | 8 ms | 16 ms |

About 100 ms is where a response stops feeling instant, so p95 at that or below is the goal.

## What happens today when the palette opens

1. Option+Space is a Hammerspoon hotkey (`config/hammerspoon/init.lua:204`) that calls
   `feature.toggle` in `config/hammerspoon/features/windows.lua:233`.
2. It reads the clipboard and parses `~/.config/omv/snippets` from disk.
3. It starts `aerospace list-windows --all` (`windows.lua:239`) and waits for the answer
   before doing anything else. AeroSpace's CLI is a client that asks AeroSpace.app over a Unix
   socket, so each call starts a process too.
4. In the callback, `installedApps()` (`windows.lua:139`) reads five app folders again.
5. `card.html` (`config/hammerspoon/card.lua:489`) builds a whole document: the CSS
   (`card.lua:26`, about 70 lines), the rows, `calc.js` (226 lines), `transform.js` (145
   lines) and the card's script (`card.lua:96`, about 285 lines).
6. `shell.show` (`config/hammerspoon/shell.lua:297`) runs the theme recolor (`theme.recolor`,
   a `gsub` over the whole page) and calls `view:html(html)`. WebKit treats that as a new
   page: it parses the HTML and CSS, compiles and runs about 650 lines of script, lays out,
   and paints. The load is asynchronous, so the call returns long before the paint.
7. `hs.focus()` (`shell.lua:312`) makes Hammerspoon the active app, so typing reaches the
   card. On close, `previous:activate()` (`shell.lua:128`) makes the app you were in active
   again. Both are app switches that the window server, AeroSpace and borders all see.
8. Once loaded, the page asks for currency rates and browser tabs, which arrive later.

A card opened from the bar goes through more first: SketchyBar runs its click script, which
runs `config/sketchybar/.config/sketchybar/hs.sh`, which runs `perl` for the time limit,
which runs `hs -t 2 -c`, which reaches Hammerspoon over `hs.ipc`. That's three programs
started before step 1.

`shell.lua:111` says showing new HTML costs about 6 ms. That is the time `view:html()` takes
to return, not the time until the card is drawn, and nothing measures the second number yet.

### Likely costs, to be measured

1. WebKit loading a whole page on each open (step 6).
2. Switching the active app twice (step 7).
3. Waiting on `aerospace list-windows` (step 3).
4. Reading the app folders (step 4).
5. For bar clicks, the chain of programs before Hammerspoon.

## Research

The web fetch tool couldn't reach hammerspoon.org or its mirrors from this session, so the
Hammerspoon facts below come from search results that quote those pages, not from the pages
themselves. The checks in step 4 settle the ones that matter on the Mac itself.

### Reusing a loaded page in WebKit

- Reports from developers agree that updating a loaded page with JavaScript is faster than
  loading new HTML for each update, though none of the measurements found is rigorous. Step 1
  measures it on the Mac.
- NetNewsWire saw lag when each load changed the page's `baseURL`, and fixed it by loading a
  template once and updating it.
- Making a web view before it is needed ("warming up") is a known way to cut its first load.
  omv already makes its one web view at startup.
- Load times regress between macOS versions. One report, from an iOS app running on macOS
  26.2, found about 3 seconds between `loadHTMLString` and the start of navigation. Measure
  on the macOS in use.

### Focus without activating Hammerspoon

- Spotlight- and Alfred-style launchers use a non-activating panel (an `NSPanel` with the
  `nonactivatingPanel` style). It takes typing while the app you were in stays active, so
  closing it needs no switch back. Raycast is a native Swift and AppKit app built this way;
  its team avoided SwiftUI over worries about crashes and speed.
- For `hs.webview`, old Hammerspoon threads report that the `nonactivating` mask worked only
  together with a toolbar: without one, clicking the web view activated Hammerspoon. There's
  also no `hs.webview:focus()`. These reports are old, so current behavior is unknown until
  it's tried (step 4).

### GPUI

- The official `gpui` crate on crates.io is still 0.2.2, published 2025-10-22. In a Zed
  discussion on 2026-10-30, the Zed team said they are setting up automated GPUI releases.
  A secondary report from 2026-11-23 says GPUI is moving to its own repository; Zed hasn't
  announced that itself.
- GPUI is pre-1.0 and its documentation is thin. Forks such as gpui-ce and gpui-unofficial
  publish builds in the meantime.
- Its `PopUp` window kind is a non-activating `NSPanel` on macOS, so a GPUI palette could
  keep focus where it was.
- The costs stay as discussed: a Rust toolchain on every Mac, or signed and notarized
  binaries; a rewrite of each card's HTML, CSS and JavaScript; and an API that changes with
  Zed.

### Other Rust interfaces

egui, iced, Slint and Makepad all run on macOS. No source measured how fast any of them opens
a launcher window. All of them have the same toolchain and distribution costs as GPUI.

### Rust window managers and bars

- **Rift** (acsandmann/rift): a Rust tiling window manager for macOS with several layouts,
  config that reloads in place, and an IPC that SketchyBar can use. Last push seen: 2026-02-27.
- **Paneru** (karinushka/paneru): a Rust window manager that scrolls windows along a strip,
  like niri. It's on Homebrew and crates.io. Last push seen: 2026-01-19.
- Both are young. Replacing AeroSpace with either wouldn't speed up the cards; they're drawn
  by Hammerspoon, not by the window manager.
- No Rust replacement for SketchyBar turned up. The alternatives are in Swift: StableBar,
  StatusBar, EasyBar and Nibar. SketchyBar is in C and isn't what's slow.

### Spaceman

Spaceman (Jaysce/Spaceman) is a Swift menu bar app that shows macOS's own Spaces; it needs
macOS 15. AeroSpace doesn't use macOS Spaces: it keeps every workspace in one Space and hides
the windows of the others. So Spaceman would show a single Space, and omv's bar already shows
AeroSpace's workspaces.

### AeroSpace's CLI

Each `aerospace` command starts a client that asks AeroSpace.app over a Unix socket. In one
user's report, `aerospace list-apps` took about a second while a heavy app was running. AeroSpace's
maintainer says a very large number of windows slows it down. A third-party Go library talks
to the socket directly to save the process start.

### Hammerspoon 2

- Hammerspoon 2 rewrites Hammerspoon in Swift with JavaScriptCore, and scripts are written in
  JavaScript rather than Lua. It's in beta: Beta 5 came out on 2026-11-30. The project calls
  it experimental and warns that the JavaScript API may change radically without warning.
- It needs macOS 27 or later. It's a separate app with its own config, so it can run next to
  Hammerspoon 1.
- `hs.webview` becomes `hs.ui.webview`, built on SwiftUI's `WebView` (macOS 26 or later). A
  way for the page to send messages back to the script was added only recently
  (Hammerspoon2 issue #288 and pull request #294).
- The maintainer said they don't want to keep maintaining a 100,000-line Objective-C
  program, which is what Hammerspoon 1 has become. That makes Hammerspoon 2, not Rust or GPUI, the long-term question
  for omv's 18,800 lines of Lua.
- Steps 3 and 5 also help with a later move: a card that is a loaded page fed by messages, or
  a helper fed over stdin, depends less on `hs.webview` itself.

## Plan

Each step is one branch and pull request. Each ends with the measurements from step 1 on the
same Mac, before and after.

### Step 1: measure

- [ ] Add a `card-timings` flag, off by default, in `config/hammerspoon/flags.lua`.
- [ ] Add `config/hammerspoon/cardtimings.lua` with no Hammerspoon dependency. It formats one
      line per open: the time, the card, and the milliseconds for each step (the AeroSpace
      answer, the app scan, building the page, loading it, first paint) and the total.
      It also summarizes a log into p50 and p95 per card.
- [ ] In the card's script, after the second `requestAnimationFrame` following load, post
      `{ type: "painted" }` once. `shell.lua` records the time and doesn't pass that message on
      to the feature.
- [ ] Write the lines to `~/.local/state/omv/cards.log`, never to the console, as `stalls.lua`
      does.
- [ ] Time steps 3 and 4 of the palette, and the time from the start of `shell.show` to
      `painted`.
- [ ] Time the bar's chain from outside on the Mac (`brew install hyperfine`):
      `hyperfine 'hs -t 2 -c "return 1"'` and
      `hyperfine "aerospace list-windows --all --format '%{window-id}|%{app-name}|%{workspace}|%{window-title}'"`.
- [ ] Tests: `tests/cardtimings_test.lua` for the line format and the percentiles. Add a
      contract test that the card's script posts `painted` exactly once.
- [ ] On the Mac, with the flag on: open the palette, the system menu, Wi-Fi, the calendar and
      a list card 20 times each, and write the p50 and p95 here.

### Step 2: open faster

- [ ] **Keep the app list in memory.** `installedApps()` reads the folders once, and again
      only when an `hs.pathwatcher` on those folders reports a change, half a second after
      the last one.
- [ ] **Show before AeroSpace answers.** Open the palette straight away with the window rows
      from the last open, plus apps, commands and snippets. When `list-windows` answers, send
      the fresh window rows with `evaluateJavaScript("omvWindows(...)")`, the way `omvTabs` and
      `omvFiles` already arrive later (`card.lua:533`, `card.lua:538`). Keep the typed text and
      the selection. Picking a window that has closed since shows an alert, not an error. The
      `opening` counter (`windows.lua:79`) already drops answers meant for a palette that has
      closed.
- [ ] **Recolor once per theme.** `theme.recolor` remembers its result for the card's CSS
      until `shell.setTheme` gives new colors, so an open doesn't run `gsub` over a large page.
- [ ] Tests: palette rows put together from cached and fresh windows; the recolor cache
      emptied on a theme change.

### Step 3: one loaded page

The largest change, and probably the largest gain.

- [ ] Load one "frame" page at startup, and again after a theme change. It holds the
      recolored CSS, the card's script, `calc.js` and `transform.js`, and has one entry point,
      `omvShow(card)`. It posts `ready` when loaded.
- [ ] Split `card.html` into `card.parts(screen)`, which returns the body's classes and data
      attributes, the inner HTML and the per-card values such as `omvClip`. `card.html` stays,
      built from `card.parts`, for the fallback and for the existing tests.
- [ ] `shell.show` sends cards built by `card.html` as
      `omvShow({ name, body, data, inner, clip })`. The page swaps the body's contents and
      starts the card. Cards built by other renderers (`card.big`, `calendar.html`,
      `network.html`, `keymap.html`, `notepad.html`, and the panel cards) keep
      `view:html()` until step 1's numbers say they need moving.
- [ ] Make the card's script restartable: wrap it in `omvStart()`. Register its listeners
      with an `AbortController`'s `signal`, aborted before each new card, so they never pile
      up. Reset its timers (`filesTimer`, `soundsTimer`) and its state (`rates`, `soundIds`).
- [ ] Fall back to `view:html(card.html(screen))` until the frame page has posted `ready`,
      and when `omvShow` throws.
- [ ] Tests: `card.parts` gives the same document as today's `card.html`; contract tests that
      the script registers every `document` listener with the signal, and that `shell.show`
      takes the frame page for `card.html` cards. For JavaScript, test the pure parts with
      `node`, as `tests/calc_test.mjs` does.

### Step 4: leave focus where it is

An experiment. Done on the Mac, it may fail.

- [ ] In the Hammerspoon console: `hs.inspect(hs.webview.windowMasks)`, to see whether
      `nonactivating` is one of the masks.
- [ ] Try `view:windowStyle({ "borderless", "nonactivating" })` without `hs.focus()`. Check
      that typing reaches the card while the app you were in stays active; that Escape
      closes it; and that a click outside closes it. Losing focus may no longer tell the card
      to close, so a mouse-down `hs.eventtap` outside the card's frame may be needed.
- [ ] If it works: drop `previous:activate()` on close. Paste-back (`shell.pasteBack`) can
      paste at once, since the window you were typing in never lost focus.
- [ ] If it doesn't work, write down what happened here and go to step 5's decision.

### Step 5: decide on a native card

Only if, after steps 2 to 4, the palette is still over its p95 target, or step 4 failed:

- [ ] Build `config/hammerspoon/card.swift`, a helper that keeps running, the way
      `lyrics-window.swift` does. It's an `NSPanel` with the `nonactivatingPanel` and
      `borderless` styles, that can become key, holding a `WKWebView` with step 3's frame page.
      It reads `{ show, hide, frame, js }` as JSON lines on stdin, and writes the page's
      messages to stdout.
- [ ] `shell.lua` talks to it through `hs.task` instead of `hs.webview`. The Lua renderers,
      their tests and the features stay the same.
- [ ] It's built with `swiftc` like omv's other helpers, so it needs no new toolchain.
- [ ] Only if step 1 then shows WebKit's own layout and paint as the largest cost: prototype
      the palette drawn natively, in AppKit or in GPUI, behind a flag, with the same
      messages. Compare install time, binary size and p95 before choosing.

### Step 6: bar clicks

Only if step 1 shows the chain from the bar is a large share of a bar click:

- [ ] Have Hammerspoon listen on a Unix socket (`hs.socket`) in `~/.local/state/omv`. The
      click scripts send the card's name with `nc -U`: one program instead of three, and no
      console mirroring. Keep `hs.sh` as the fallback when the socket is missing.
- [ ] Tests: a contract test that each bar click script uses the socket first.

## Not doing now

| Idea | Why not |
|---|---|
| Rewrite omv in Rust | About 110 calls into 48 Hammerspoon modules would need rebuilding on `objc2`, each with its own permissions and edge cases. Install would need signed binaries or a Rust toolchain on every Mac. It's months of work before anything feels faster, and the slowness found is in how cards open, which a rewrite would repeat. |
| GPUI for the cards now | The official crate hasn't had a release since 0.2.2 in October 2025, and it's pre-1.0. It needs Rust on every Mac, and every card rewritten. It stays an option in step 5, behind the same messages. |
| Spaceman | It shows macOS Spaces. AeroSpace keeps every workspace in one Space, and omv's bar already shows them. |
| Rift or Paneru instead of AeroSpace | Young projects. They wouldn't change how fast cards open. |
| Hammerspoon 2 now | Experimental, needs macOS 27, and means rewriting 18,800 lines of Lua in JavaScript. Revisit once it's stable. |

## Review focus

1. Listeners piling up in the shared page: a key handled twice picks twice. Covered by the
   `AbortController` contract test in step 3.
2. Rows out of date: picking a window that closed between the cached open and the fresh list.
3. Late answers: AeroSpace, tabs or files arriving for a card that has closed or been
   replaced.
4. A theme change while a card is open.
5. Focus: Escape, a click outside, and paste-back, after step 4.
6. Memory: one page that lives for good. Watch the health lines in `stalls.log` for growth.

## Files

| File | Change |
|---|---|
| `config/hammerspoon/cardtimings.lua` *(create)* | Timing lines and percentiles, no Hammerspoon dependency |
| `config/hammerspoon/flags.lua` | `card-timings` flag |
| `config/hammerspoon/shell.lua` | Timing; the frame page and `omvShow`; the fallback; focus (step 4) |
| `config/hammerspoon/card.lua` | `card.parts`; the restartable script; `painted` |
| `config/hammerspoon/theme.lua` | The recolor cache |
| `config/hammerspoon/features/windows.lua` | The app list cache; showing before AeroSpace answers; `omvWindows` |
| `config/hammerspoon/card.swift`, `card.sh` *(create, step 5 only)* | The native card helper and its build |
| `config/sketchybar/.config/sketchybar/hs.sh` *(step 6 only)* | The socket first, `hs` as the fallback |
| `tests/cardtimings_test.lua`, `tests/card_test.lua`, `tests/config_contract_test.py` | Tests above |

## Sources

- Hammerspoon 2: [hammerspoon.org](https://www.hammerspoon.org/),
  [releases](https://github.com/Hammerspoon/Hammerspoon2/releases),
  [migration guide](https://www.hammerspoon.org/2/main/js/migration-guide.html),
  [Show HN: Hammerspoon 2 Beta 1](https://news.ycombinator.com/item?id=50606408),
  [1.1.0 and the future](https://groups.google.com/g/hammerspoon/c/H2gJkP45omI),
  [hs.ui.webview messages, #288](https://github.com/cmsj/Hammerspoon2/issues/288),
  [#294](https://github.com/cmsj/Hammerspoon2/pull/294)
- `hs.webview` and focus:
  [hs.webview docs](https://www.hammerspoon.org/docs/hs.webview.html),
  [#1193](https://github.com/Hammerspoon/hammerspoon/issues/1193),
  [#3073](https://github.com/Hammerspoon/hammerspoon/issues/3073),
  [#2062](https://github.com/Hammerspoon/hammerspoon/pull/2062),
  [Electron #35815](https://github.com/electron/electron/issues/35815)
- WebKit:
  [NetNewsWire's latency](https://inessential.com/2019/04/04/wkwebview_rendering_latency_in_10_14_4.html),
  [pre-rendering a web view](https://developer.apple.com/forums/thread/757450),
  [macOS 26.2 delay](https://developer.apple.com/forums/thread/810699),
  [warming up](https://github.com/bernikowich/NSTViewWarmuper),
  [communication latency](https://blog.persistent.info/2015/08/wkwebview-communication-latency.html)
- GPUI:
  [Zed discussion #55271](https://github.com/zed-industries/zed/discussions/55271),
  [Zed issue #66275](https://github.com/zed-industries/zed/issues/66275),
  [GPUI's own repository](https://alphasignal.ai/news/zed-breaks-gpui-out-of-its-editor-monorepo-into-a-standalone-rust-package),
  [PopUp as a non-activating panel](https://git.secluded.site/zed/commit/44553875d0ec0e5445b428e5c0339054410b8800),
  [gpui-ce](https://github.com/gpui-ce/gpui-ce/pull/408),
  [Rust GUI overview](https://blog.logrocket.com/state-of-rust-gui-libraries)
- Window managers and bars: [Rift](https://github.com/acsandmann/rift),
  [Paneru](https://formulae.brew.sh/formula/paneru),
  [StableBar](https://raw.githubusercontent.com/Seb-GRAF/StableBar/main/README.md),
  [StatusBar](https://github.com/hytfjwr/StatusBar), [EasyBar](https://gi8lino.github.io/easybar/)
- Spaceman and AeroSpace: [Spaceman](https://github.com/Jaysce/Spaceman),
  [AeroSpace's guide](https://nikitabobko.github.io/AeroSpace/guide),
  AeroSpace slowness reports [#131](https://github.com/nikitabobko/AeroSpace/issues/131),
  [#218](https://github.com/nikitabobko/AeroSpace/issues/218) and
  [#497](https://github.com/nikitabobko/AeroSpace/issues/497),
  [aerospace-ipc](https://awesome.ecosyste.ms/projects/github.com%2Fcristianoliveira%2Faerospace-ipc)
- Raycast: [a technical deep dive](https://www.raycast.com/blog/a-technical-deep-dive-into-the-new-raycast)
