Kind: work
Task: daily outside-material list, {{TODAY}}. One-shot: list every new first-party post since {{SINCE}}, then finish.

Sources (each line names its feed or index page and what to list):
{{SOURCES}}

Topic search does not apply here: list every post or release published on or after {{SINCE}}, whatever its subject.
Read only titles, dates and links. Do not read or summarise the posts: the weekly run does that.

The window starts before the last run on purpose, to catch what that run missed.
Check the links of that window against {{LIST}} first (`grep -F <url>`), and add only the missing ones.

Add each new item with one command; the tool writes the list ({{LIST}}) and skips a link already listed:
`outside-material add daily --source "<source name>" --published <YYYY-MM-DD> --title "<title>" --url <url>`
- Release notes: one item per release, not per change.
- A source you cannot reach: say so in your report, with the reason.

Budget: {{CAP}} tokens. Run `outside-material budget --cap {{CAP}}` after each source to see what is left.
The cap is not a hard stop. If it runs low, finish the source you are on and close the run.

Done when: `outside-material done daily --tokens <used, from budget> --since {{SINCE}}` has run.
It counts the items and writes "nothing new" itself. Report its output line.
