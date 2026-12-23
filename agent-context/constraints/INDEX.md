# Constraints Index

> Last updated: 2026-12-23

## By Severity

### Critical

| Constraint | Category | Scope |
|------------|----------|-------|
| [no-permission-bypass](no-permission-bypass.md) | security | All personas |
| [code-style-skill-language-convention](code-style-skill-language-convention.md) | code-style | `skills/*/SKILL.md`, `agents/*.md` |

### High

| Constraint | Description |
|------------|-------------|
| [hook-source-of-truth](hook-source-of-truth.md) | Hooks managed in `hooks/<category>/` + deployed via `scripts/install.sh` only |
| [agent-behavior-verify-before-conclude](agent-behavior-verify-before-conclude.md) | Require quantitative + qualitative evidence before conclusions |
| [git-workflow](git-workflow.md) | Work directly on `main`; review before pushing (public repo). Repo-scoped, not inherited |
| [code-style-requirement-sentences](code-style-requirement-sentences.md) | English requirement sentences use one RFC 2119 keyword + ASD-STE100 rules; checked by `req-lint`. All personas |
| [architecture-one-agent-control-path](architecture-one-agent-control-path.md) | One way to start, watch, message, stop and get reports from agents, for every model and use; outlives cmux. All personas |
| [architecture-l1-environment-neutral](architecture-l1-environment-neutral.md) | L1 holds only environment-neutral content; machine/job specifics, local numbers and lower-layer names go below L1. Repo-scoped |
| [architecture-launchd-job-named](architecture-launchd-job-named.md) | Per-user launchd jobs are registered only with `launchd-job install`, so macOS shows each under its own name, never an interpreter's; one check (`launchd-name-lint`) runs in `scripts/verify.sh` and in a hook before `launchctl` loads a plist; a job that needs a privacy permission runs from a named app bundle. All personas |
| [code-style-timeline-app-design](code-style-timeline-app-design.md) | A change to the timeline app follows `cmux/timeline-app/DESIGN.md`; `screen-check` draws it before and after and fails on a new fault. Repo-scoped |

### Medium

_None yet_
