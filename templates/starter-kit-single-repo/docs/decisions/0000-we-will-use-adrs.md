# ADR-0000: We will use Architecture Decision Records

- **Status**: Accepted
- **Date**: <YYYY-MM-DD — fill in when you adopt this>
- **Deciders**: <team>

## Context

This repository's technical decisions are currently spread across:
- Slack / Teams / chat threads (unsearchable, ephemeral)
- Meeting notes (buried in a doc tree nobody reads)
- Individual engineers' memory (leaves with them)
- Commit messages (too small for architectural context)
- README (grows into a design doc, hard to navigate)

New engineers repeatedly ask "why did we choose X over Y?" and get
different answers from different people. Some of those answers are
wrong. Some are outdated.

We need a single, greppable, versioned record of architectural
decisions.

## Decision

We will document architectural decisions using **ADRs** (Architecture
Decision Records) in [Michael Nygard's format](https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions),
stored in `docs/decisions/` in this repository.

An ADR is created when a decision is made that would be hard, slow, or
expensive to reverse later. See `docs/decisions/README.md` for the full
"when to write one" rubric.

## Consequences

### Positive

- Decisions are versioned, searchable, and diffable (they live in git)
- New engineers can read `docs/decisions/` and understand how the system
  arrived at its current shape
- Future decisions can reference past ones (`Supersedes ADR-0007`)
- The act of writing an ADR forces the author to name alternatives and
  their trade-offs — decisions get better

### Negative

- Requires discipline: engineers must remember to write ADRs
- Some team members will resist writing docs — needs sustained
  reinforcement in code review
- ADRs can become stale if not updated (mitigated by making them
  append-only — write a new ADR that supersedes rather than editing)

### Neutral

- ADRs are optional for reversible/small decisions — we're not
  requiring one per PR
- The format may evolve; we can amend this ADR later or supersede it

## Alternatives Considered

### Alternative A: Continue with the status quo (chat + memory + README)

- **Pros**: Zero setup cost, no new process
- **Cons**: Everything listed under "Context" above
- **Why rejected**: The pain is already real and growing

### Alternative B: Design docs in a wiki (Confluence, Notion, etc.)

- **Pros**: Rich formatting, familiar tooling
- **Cons**: Not versioned with the code; drifts out of sync; requires
  external auth; searchable only by people with wiki access
- **Why rejected**: Decisions belong next to the code they govern

### Alternative C: Long-form design docs in `docs/`

- **Pros**: Flexible; can cover more than one decision at a time
- **Cons**: Nobody reads a 40-page doc; hard to know which parts are
  still current; no structure for "why not X"
- **Why rejected**: ADRs are the right granularity — one decision, one
  file, always searchable

## References

- [Michael Nygard, "Documenting Architecture Decisions" (2011)](https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions)
- [adr.github.io](https://adr.github.io/) — pattern catalog and tooling
- `docs/decisions/README.md` — workflow and lifecycle in this repo
- `AGENTS.md` — how AI agents interact with ADRs (Loop 3: Decision capture)
