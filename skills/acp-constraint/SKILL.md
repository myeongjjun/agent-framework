---
name: acp-constraint
version: 1.4.1
description: >
  Add, update or review constraints in /agent-context/constraints/ directory.
  Use to define rules that agents never break.
trigger_phrases:
  - "add constraint"
  - "update constraint"
  - "change constraint"
  - "check constraints"
  - "project constraints"
  - "제약조건"
  - "제약 추가"
  - "constraint 추가"
  - "제약 수정"
  - "constraint 수정"
  - "list constraints"
  - "sync constraints"
  - "constraint 동기화"
---

# ACP Constraint — Manage Project Constraints

## ACP Integration

This skill follows the ACP rules defined in AGENTS.md.

**Important:**
- Do not edit `agent-context/constraints/` outside this skill.
- Create and update constraints through this skill (`/acp-constraint`) only.
- Direct edits can break context synchronization.

**Workflow:**
1. Define a non-negotiable rule.
2. Invoke the `/acp-constraint` skill.
3. Create the constraint (Mode 2) or update it (Mode 4), and update `INDEX.md`.
4. If severity is `critical`, sync an inline summary to `AGENTS.md`.

## Purpose

Create and manage constraints in the `/agent-context/constraints/` directory. Constraints are rules that agents always follow.

This skill is the only supported way to create or update constraints.

## When to Use

- Defining security requirements (no secrets in code)
- API compatibility rules (backward compatibility)
- Code style requirements (strict mode)
- Architecture boundaries (module dependencies)
- Performance requirements (latency SLOs)
- Changing the text, scope, severity or checks of an existing constraint

## Modes

### Mode 1: List Constraints

Trigger: "check constraints", "list constraints"

List all constraints with name and severity.

### Mode 2: Add Constraint

Trigger: "add constraint"

1. **Verify ACP structure** - Check `agent-context/constraints/` directory exists
2. **Gather information** - Name, Category, Severity, Description, Scope, Rationale
3. **Generate filename** - `<category>-<name-slug>.md`
4. **Create constraint file** - Use template from [templates.md](templates.md)
5. **Update INDEX.md** - Add entry to constraints index
5a. **Check IDs and trace** - Run `req-lint --trace` and `req-lint --md agent-context/constraints/*.md`; fix every finding.
6. **Sync to AGENTS.md** (critical only) - if severity is `critical`:
   - Find the `<!-- ACP:CRITICAL_CONSTRAINTS -->` to `<!-- ACP:CRITICAL_CONSTRAINTS_END -->` block in `AGENTS.md`.
   - If the block is missing, create it right below `<!-- ACP:TEMPLATE_END -->`.
   - If the block exists, merge with existing items and rewrite with deduplication (idempotent).
   - Keep local items sorted by filename (ascending), then the outside entries unchanged (Mode 3 step 2).
   - If severity is not `critical`, skip this step.
   - Recognize both severity formats:
     - `## Severity: Critical`
     - `- **Severity**: critical`
7. **Report completion** - Show created file path (+ whether AGENTS.md sync ran)
8. **Demotion/Deletion guard** - after `critical`→`high` demotion or deletion, run Mode 3.

### Mode 3: Sync Constraints

Trigger: "sync constraints"

Scan `agent-context/constraints/` and rebuild the AGENTS.md inline block in one pass.

1. **Scan** - scan constraint files only in `agent-context/constraints/`
   - Exclude: `INDEX.md`, `README.md`
   - Include only `.md` files that contain a `# Constraint:` header
   - Recognize both severity formats (case-insensitive):
     - `## Severity: Critical`
     - `- **Severity**: critical`
2. **Set outside entries aside** - read the current block before you change it.
   - An entry is local only when its link target is `agent-context/constraints/<file>` in this repo.
   - Every other entry is an outside entry, for example a link to another repo's constraint, or no link.
   - The agent MUST keep each outside entry word for word, also when its filename matches a local file.
3. **Rebuild block** - regenerate the local entries of the `<!-- ACP:CRITICAL_CONSTRAINTS -->` block in `AGENTS.md`
   - Replace the content between markers (do not append): local entries first, then the outside entries in their old order
   - When a local entry has a summary, hand-written or not, the agent MUST keep it word for word.
   - When the constraint file contradicts that summary, the agent MUST correct only the wrong part.
   - Write a new summary only for a constraint that has no entry yet
   - Sort local entries by filename (ascending)
   - Remove duplicate local entries (by filename)
   - If generated content is identical, do not modify the file (no-op)
4. **Remove if empty** - if there are zero critical constraints and zero outside entries, remove the block entirely
5. **Report** - report sync result (added/removed/reworded/no change) and the outside entries kept
   - For each reworded entry, show the old and new summary

### Mode 4: Update Constraint

Trigger: "update constraint", "change constraint"

Use this mode for every change to an existing constraint, also for one word.

1. **Find the constraint** - read the whole file, its row in `INDEX.md`, and every other mention:
   `git grep -n "<file-stem>"` (tests name the full ID `<file-stem>.R<n>`).
2. **Confirm the change** - an order from the user or the task brief that names the change is enough.
   - When no order names the change, the agent MUST show the old and new text and wait for approval.
   - When the change weakens or removes a requirement, the agent MUST tell the user which one.
3. **Edit the file** - change only the text that the order covers, and other text in the file that the change makes wrong.
   - The agent MUST use the file edit tool, because the `agent-context/` guard logs only that tool.
   - The agent MUST NOT write the change with a script or a shell command.
   - The agent MUST NOT rename the file, because each full requirement ID contains the file stem.
4. **Keep the IDs** - these rules apply to `**R<n>**` items:
   - A reworded requirement keeps its ID.
   - A new requirement takes the next number that the file never used; `git log -p -- <file>` shows removed ones.
   - A removed requirement takes its Trace row with it, and its ID stays unused.
   - When a requirement changes, the agent MUST update its Trace row and the tests that name its ID.
5. **Set `Last Verified`** - when the whole constraint was checked against the current state, set today's date.
   A wording fix alone leaves the date as it is. A file without the field stays without it.
6. **Update INDEX.md** - when the name, severity, category, scope or summary changed, change the row
   (move it when the severity changed). When `INDEX.md` changed, set its `Last updated` date.
7. **Update AGENTS.md** - when the severity is or was `critical`, or `AGENTS.md` mentions the constraint:
   - If `AGENTS.md` has the `<!-- ACP:TEMPLATE_END -->` marker, run Mode 3 (it keeps the outside entries).
   - Correct a hand-written summary only where the change made it wrong.
8. **Check** - run `req-lint --trace` and `req-lint --md <file>`; fix every finding in the changed text.
   Then read `git diff`: it shows only the ordered change and the steps above.
9. **Report completion** - show the file path, the old and new text, and what changed in
   `INDEX.md`, `AGENTS.md`, the Trace table and tests (or "none").

## AGENTS.md Inline Block Format

Location: immediately after `<!-- ACP:TEMPLATE_END -->`, before `## Project Info`.

```markdown
<!-- ACP:CRITICAL_CONSTRAINTS -->
### Critical Constraints (auto-synced)

- **{Constraint Name}**: {One-line description summary} → [`{filename}`](agent-context/constraints/{filename})
<!-- ACP:CRITICAL_CONSTRAINTS_END -->
```

## Quick Reference

**Filename format:** `agent-context/constraints/<category>-<name>.md`

**Categories:** security, api, code-style, architecture, other

**Severity levels:**
| Severity | Meaning |
|----------|---------|
| `critical` | Never broken (`MUST`) |
| `high` | Broken only with a stated exception (`SHOULD`) |
| `medium` | Prefer to follow |

**Required fields:** Category, Severity, Description, Scope, Rationale

## Templates

For detailed constraint template, see [templates.md](templates.md).

## Notes

- Constraints rarely change; change one only through Mode 4
- Use decisions (ADR) for choices; use constraints for rules
- Review constraints periodically (update `Last Verified` date)
- **Sync on deletion/demotion**: if a constraint is deleted or demoted (`critical`→`high`), remove it from the AGENTS.md inline block as well. If unsure, run Mode 3 to re-sync.
- **Scoped block update**: updates are marker-based (`<!-- ACP:CRITICAL_CONSTRAINTS -->`) and leave other sections unchanged.
- **Validation checklist**: verify all 5 scenarios: `critical create`, `critical→high demotion`, `critical delete`, `critical count = 0`, `outside entry kept`.
