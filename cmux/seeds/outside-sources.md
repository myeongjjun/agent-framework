# Outside material: first-party sources (daily list)

The daily run lists every new post or release from each source below, whatever its subject.
Add local sources below the seed list; this file is seeded once and then yours.
Form: `- <name> · <feed or index url> · <what to list>`

## Model and tool vendors
- claude.dev blog · https://claude.dev/rss.xml · every post
- Anthropic engineering · https://www.anthropic.com/engineering · every post (index page)
- Anthropic news · https://www.anthropic.com/news · product and model announcements only
- Claude Code releases · https://github.com/anthropics/claude-code/releases.atom · every stable release
- Codex releases · https://api.github.com/repos/openai/codex/releases?per_page=100 · stable releases only (`prerelease: false`; the atom feed holds 10 entries, a day of alphas)
- cmux changelog · https://raw.githubusercontent.com/manaflow-ai/cmux/main/CHANGELOG.md · each new `## [x.y.z] - date` heading (the releases feed holds only nightly and build tags)
