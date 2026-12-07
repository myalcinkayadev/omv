-- Behavior of the recording notes: a lesson's Markdown as steps to read under the camera.
-- Run through recnotes_test.sh with luajit.

local check = dofile(arg[1] .. "/tests/check.lua")
local recnotes = require("recnotes")

local steps = recnotes.parse([[
---
title: Caching
---
# Caching

A cache keeps answers close. It saves a trip to the database! Does it always help?

<!-- a note to myself
that spans lines -->
## When it hurts

- **Stale** data
- Memory, see [the docs](https://example.com)

```
SELECT * FROM users;
```
1. Measure `first`
]])
check.that("should skip front matter", steps[1].text == "Caching" and steps[1].heading == 1)
check.that("should split a paragraph into sentences", steps[2].text == "A cache keeps answers close." and steps[3].text == "It saves a trip to the database!")
check.that("should keep the last sentence", steps[4].text == "Does it always help?")
check.that("should skip HTML comments", steps[5].text == "When it hurts" and steps[5].heading == 2)
check.that("should make each list item a step without its marks", steps[6].text == "Stale data")
check.that("should keep a link's text only", steps[7].text == "Memory, see the docs")
check.that("should skip code blocks and read a numbered item", steps[8].text == "Measure first" and #steps == 8)
check.that("should not split after an abbreviation followed by lowercase", #recnotes.sentences("Use e.g. a map. Then go.") == 2)

check.that("should find the heading a step is under", recnotes.headingAt(steps, 7) == "When it hurts")
check.that("should find no heading before the first", recnotes.headingAt({ { text = "x" } }, 1) == nil)
local shown = recnotes.window(steps, 7, 3)
check.that("should show the current step first and stop at the end", #shown == 2 and shown[1].text == "Memory, see the docs")
check.that("should keep the place inside the steps", recnotes.clamp(steps, 0) == 1 and recnotes.clamp(steps, 99) == 8)
check.that("should keep the place at 1 without steps", recnotes.clamp({}, 5) == 1)
check.that("should read nothing as no steps", #recnotes.parse(nil) == 0)

local said = recnotes.parse("# Intro\n\nCaches keep answers close. Then measure the hit rate.\n\nFinally ship it to users.")
check.that("should read words in lowercase without punctuation", table.concat(recnotes.words("Hello, World! İstanbul'da"), " ") == "hello world istanbul'da")
check.that("should stay while the step's end isn't heard", select(2, recnotes.follow(said, 2, "caches keep")) == false)
check.that("should move on when the step's last words are heard", recnotes.follow(said, 2, "so caches keep answers close") == 3)
check.that("should pass a heading to the first line", recnotes.follow(said, 1, "answers close") == 3)
check.that("should jump to a skipped line by its first words", recnotes.follow(said, 2, "finally ship it") == 4)
check.that("should stay on the last step", recnotes.follow(said, 4, "to users") == 4)
check.that("should not move on nothing heard", select(2, recnotes.follow(said, 2, "")) == false)

check.finish()
