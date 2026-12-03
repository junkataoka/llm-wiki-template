# Architecture Decision Records

This directory holds ADRs (Architecture Decision Records) in
[Michael Nygard's format](https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions).

## What is an ADR

An ADR is a short markdown file capturing **one** significant technical
decision. Not a design doc, not a spec — a **decision**. If it doesn't
change how someone builds or debugs this system, it's not an ADR.

## When to write one

Write an ADR when:
- Choosing between two or more libraries/frameworks/patterns that would
  be hard to change later
- Adopting or dropping a convention that other code will depend on
- Making a trade-off with non-obvious consequences (perf vs simplicity,
  consistency vs availability, etc.)
- The team keeps re-litigating the same question

Do NOT write one for:
- Bug fixes (that's what commit messages are for)
- Renaming a variable, restructuring a function, other local refactors
- Choices that will obviously be changed within a week

## Numbering

ADRs are numbered sequentially starting from 0001:

```
docs/decisions/
├── README.md                          ← you are here
├── 0000-we-will-use-adrs.md           ← meta: why we use ADRs
├── 0001-<slug>.md
├── 0002-<slug>.md
└── ...
```

Get the next number:

```bash
ls docs/decisions/*.md | grep -oE '^docs/decisions/[0-9]+' | \
  sed 's|docs/decisions/||' | sort -n | tail -1
```

Never reuse a number, even for a rejected ADR. Mark it `Status: Rejected`
and move on.

## Lifecycle

An ADR has one of these statuses:
- **Proposed** — draft, under discussion
- **Accepted** — decided; implemented or will be
- **Rejected** — considered and declined (keep the file for the record)
- **Deprecated** — no longer applies, but not replaced
- **Superseded by ADR-NNNN** — replaced by a newer decision

Once **Accepted**, ADRs are **append-only**. If you need to change the
decision, write a new ADR that supersedes it. Do not edit the old one
except to update its status.

## Template

Copy `_template.md` when starting a new ADR:

```bash
NEXT=$(printf "%04d" $(( $(ls docs/decisions/[0-9]*.md 2>/dev/null | \
  grep -oE '[0-9]+' | sort -n | tail -1) + 1 )))
cp docs/decisions/_template.md docs/decisions/${NEXT}-<slug>.md
```

## Review workflow

1. **Draft** — open PR with `Status: Proposed`. Title: `ADR-NNNN: <title>`.
2. **Discuss** — reviewers comment inline. Rewrite until consensus.
3. **Merge** — flip to `Status: Accepted`, merge to `main`.
4. **Implement** — the implementing PR references the ADR number in its description.

If you have a scheduled evaluator (see
`.github/workflows/adr-evaluator.yml.example`), it will post a
different-model second-opinion comment on any ADR PR — treat that as one
more reviewer, not as authoritative. Humans decide.

## References

- [Michael Nygard's original post (2011)](https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions)
- [adr.github.io](https://adr.github.io/) — pattern catalog
- [`AGENTS.md`](../../AGENTS.md) — how agents interact with ADRs
