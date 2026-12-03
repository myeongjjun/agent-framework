# Configs

Shared configuration sources installed by the L1 framework.

## Structure

| Path | Purpose |
|---|---|
| [`claude/statusline.sh`](claude/statusline.sh) | Claude Code statusline: workspace, model, Git state, context and usage, with local health-cache badges. Requires `jq`. |

## Usage

[`scripts/install.sh`](../scripts/install.sh) copies the statusline to
`~/.claude/statusline.sh`; a copy written by another layer is preserved.
The caller supplies Claude's status JSON on stdin. Enabling the statusline
in Claude settings belongs to the local setup.

cmux profile seeds live in [`cmux/seeds/`](../cmux/seeds/). This directory has
no Codex settings or Cursor rules.
