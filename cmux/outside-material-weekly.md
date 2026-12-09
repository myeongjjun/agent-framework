Kind: work
Task: weekly outside-material topic search, {{TODAY}}. One-shot: find what appeared since {{SINCE}} on the topics
below, add at most 10 items, then finish.

Scope (topics, tiers, the problem each one is about):
{{SCOPE}}

- Tier 1 topics: search in depth and read the originals.
- Tier 2 topics: skim titles and abstracts only.
- The first-party sources are listed daily in {{LIST}}. Read the ones listed since {{SINCE}} that touch a topic;
  search other sources (papers, practitioner posts, release notes) with the topic questions.
- Only material published on or after {{SINCE}}.

Add each item with one command; the tool writes the list, skips a link already listed and stops at 10:
`outside-material add weekly --topic <n> --title "<title>" --url <url> --showed "<what it showed>" --touches "<our problem, from the scope>" --read yes|no`
- For each tier 1 topic with nothing new: `outside-material add weekly --topic <n> --none`.
- The tool writes the "observe" ring only. Moving items to trial, adopt or hold is the methodology review.
- Do not change rules, agents, tools or the scope.

Budget: {{CAP}} tokens. Run `outside-material budget --cap {{CAP}}` after each topic to see what is left.
The cap is not a hard stop. If it runs low, skim the remaining topics and close the run.

Done when: `outside-material done weekly --tokens <used, from budget> --since {{SINCE}}` has run. Report its output line.
