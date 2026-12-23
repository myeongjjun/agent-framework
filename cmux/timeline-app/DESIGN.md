# Timeline app: design standard

Every session that changes the timeline app reads this file first. It covers
the page (`cmux/office/timeline.html`), its data code
(`cmux/cases/src/cases/{timeline,daily}.py`) and the launcher (`main.swift`).
A rule here comes from a choice the user made, a measured fault, or Apple's
Human Interface Guidelines (HIG). "Checked" marks a rule that `screen-check`
measures; the other rules need eyes on the pictures.

## Purpose

The user opens the window and knows within five seconds how many answers they
owe and which one to give first. Everything else is second.

## Order

- The page MUST show the first question that waits for an answer within the top 300 px. (Checked)
- The page MUST list an answered question apart from an unanswered one.
- A row that needs the user MUST NOT look weaker than a row that does not.
- The page MUST keep the reason of an urgent row visible without a click.

## Row

- Every row MUST have the same columns: state, title and one line, bar, time, button.
- When a row holds a question, its title MUST be the question, not the session name.
- When a question waits for an answer, the page MUST show it whole. (Checked)
- When a row has no data, it MUST keep its columns and say that there is none.
- When a row can be answered on the page, it MUST have the accent button.
- When a row cannot be answered on the page, it MUST NOT have the accent button.

## Colour

- A colour MUST have one meaning on the whole page: orange waits for the user, blue works.
- When a state is neither, the page MUST show it in grey with a mark or a word.
- The page MUST NOT tell a state by colour or by fading alone. (HIG, Color)
- Text MUST have a contrast of 4.5:1 or more in light and dark. (HIG, Dark Mode; checked)
- The page MUST take each colour from a named variable in `:root`. (Checked)

## Numbers and charts

- A number panel MUST name its measure in the words of a plain sentence.
- When the page shows a ratio, it MUST show the count or the time it was taken from.
- A comparison MUST stand beside the measure it compares.
- When too few days exist to compare, the page MUST say so.
- A chart MUST mark today and one reference level, and leave the other values to hover.
- When a number sums several sessions, its label MUST say so.

## Words

- The page MUST use words the user uses, not the names of internal roles or stages.

## macOS

- Text MUST NOT be smaller than 11 px; the usual size is 13 px. (HIG, Typography; checked)
- When a control acts on the whole window, it MUST be in the toolbar and in a menu. (HIG, Toolbars)
- The page MUST NOT animate an action that is used many times a day.
- The page MUST NOT lay text over text or grow wider than a window of 900 px. (Checked)

## The screen check

`cmux/timeline-app/screen-check` draws the page in the app's own engine, before
and after the change, on one made-up day: light, dark, narrow, trend, all rows
unfolded, empty, and many rows. It writes the pictures and `compare.html` to
`.agent/screen-check/` and measures the rules marked "Checked".

`screen-known.txt` lists the faults the page still has. A new fault fails the
check. A listed fault that is gone fails it too, until its line is removed, so
the list only gets shorter. `tests/run.sh` runs the same check without the
before pictures.

A passing check does not mean the page is good. Look at the pictures.

## How this file grows

- Once a week, one session SHOULD read `brief timeline --usage` and the user's remarks, unless the app did not change.
- That session MUST bring at most one improvement, as a before and an after picture.
- When the user picks it, the session MUST add the rule behind it to this file.
- When the same remark comes twice, the session MUST turn it into a check.
- When a rule has not helped, the session MUST propose to remove it.
