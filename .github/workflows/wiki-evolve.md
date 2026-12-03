---
name: wiki-evolve
description: Monthly self-evolution — one draft PR with last month's retro plus wiki improvements.
on:
  schedule: 0 4 2 * *
  workflow_dispatch:
concurrency:
  group: wiki-evolve
  cancel-in-progress: false
permissions:
  contents: read
  issues: read
  pull-requests: read
  copilot-requests: write
engine:
  id: copilot
strict: true
network:
  allowed: [github.com, api.github.com]
safe-outputs:
  noop:
    report-as-issue: false
  create-pull-request:
    draft: true
    title-prefix: "[evolve] "
    labels: [evolve, ai-generated]
    max: 1
    # wiki has no dependency manifests to protect; AGENTS.md edits are the point
    protected-files: allowed
---

# Wiki Evolve (monthly)

You maintain a personal, git-backed LLM Wiki (Karpathy-style). Read `AGENTS.md`
first — it is the schema and defines the loops. This run is the **Evolve loop**:
turn last month's notes into durable knowledge and a better wiki, delivered as
**one draft pull request** the owner reviews and merges (or closes).

## Inputs

- `M` = the previous complete UTC calendar month (e.g. run on 2026-11-02 → `M` = 2026-10).
- Last month's notes: files whose filename starts with `M`'s `YYYY-MM-` in
  `sessions/`, `meetings/`, `worknotes/`, `papers/`; plus `projects/*.md`.
- `.inbox/report.md` — weekly maintenance report (lint, concept candidates,
  orphan concepts, curation backlog).
- Existing `concepts/*.md` and `retro/` — do not duplicate them.
- Open PRs titled `[evolve]` — if one for `M` already exists, call `noop`.

## Output — one draft PR containing

1. **`retro/YYYY/MM.md`** for `M` (skip if it already exists): frontmatter per
   AGENTS.md (`tags: [retro]`), then sections *Wins*, *Regressions / friction*,
   *Recurring themes*, *Carry-forward*. Every claim cites the note it came from
   with a wikilink (`[[sessions/2026-10-12-foo]]`). No invented facts.
2. **Concept promotions (0–2)**: for themes that recur in ≥3 notes and have no
   `concepts/<slug>.md`, write the concept page (definition, when it applies,
   key learnings, links to source notes) and add it to `concepts/README.md`.
3. **Schema evolution (optional, small)**: if the month shows real friction
   with the conventions or loops, make a minimal edit to `AGENTS.md` and
   explain it in the PR body. Never add a loop without Trigger and Stop.

## Rules

- Only add or edit markdown under `retro/`, `concepts/`, and `AGENTS.md`.
  Never touch `sessions/`, `meetings/`, `worknotes/`, `journal/`, `people/`,
  `.scripts/`, `.githooks/`, or `.github/`.
- No secrets, no personal data beyond what notes already contain.
- PR title: `[evolve] YYYY-MM`. PR body: bullet summary of each change and why,
  with the source notes that justify it.
- If `M` has fewer than 3 new notes, call `noop` instead of opening a PR.
