# ADR-014: Move toward independent policies, knowledge, specifications and adapters in stages

- **Date**: 2026-12-14
- **Status**: Accepted
- **Deciders**: user
- **Supersedes**: none

## Context

The framework combines reusable definitions, experience, policy and session control.
The CSP file backend supports local revision handling. OFS describes tasks and workers,
but all three current role definitions lose tool restrictions in a core-only conversion.
Neither result demonstrates equivalent enforcement in both interactive clients.

## Decision

Adopt the staged transition (B) toward independent artifacts and minimal adapters (C).
Start with the ADR-013 installation gate and external project provenance checks.
Keep the existing control path and separate binding policy from empirical knowledge.
Evaluate CSP for selected lessons and OFS for portable evaluation inputs before
changing any source of truth. This decision approves no dependency, deployment,
external synchronization, deletion or additional agent launcher.

## Alternatives Considered

| Alternative | Pros | Cons |
|---|---|---|
| Keep the integrated framework indefinitely | No migration | Keeps duplicated maintenance |
| Replace it with a single runtime now | Fewer local components in principle | Session, policy and provenance gaps remain |

## Consequences

- Each handoff needs evidence of compatibility, rollback and lower ownership cost.
- An unsupported handoff leaves the existing local owner in place.
- The framework can retire once independent artifacts and tools meet those conditions.

## References

- [Architecture review](../../docs/csp-ofs-architecture-review-2026-12-14.md)
- [ADR-013](2026-12-14-agent-scout-without-committee.md)
- [One agent control path](../constraints/architecture-one-agent-control-path.md)
