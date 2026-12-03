<!--
  AGENTS.md — schema for AI coding agents working in this repo.
  This is a STARTER file. Every <TODO> below is a decision the repo owner
  should make in the first hour of adopting this kit. Delete this comment
  block once you've filled in the TODOs.

  Adapted from: [[concepts/porting-loop-engineering-to-teams]] in the
  LLM Wiki reference vault. Kept intentionally short — 60 lines beats
  600 lines every time.
-->

# AGENTS.md

Read this file first. Every session. It defines how AI coding agents
(Copilot, Claude Code, Codex, Cursor, Aider, ...) should work in this
repository.

## Purpose

<TODO: one sentence — what does this repo do, and what should agents help with?>

Example: "Backend API for the widget service. Agents help with feature
implementation, test coverage, and dependency upgrades. Agents do NOT
touch production configs or IaC."

## Directory Taxonomy

```
<TODO: paste `tree -L 2 -d` output, prune to the dirs that matter>
```

Where things go:
- `src/` — production code
- `tests/` — test suite (mirrors `src/` layout)
- `docs/decisions/` — Architecture Decision Records (ADRs). See `docs/decisions/README.md`.
- `.wiki/sessions/` — auto-generated session log (gitignored; local only)
- `<TODO: any repo-specific dirs>`

## Conventions

- **Branch names**: `<TODO: e.g., feat/<ticket>-<slug>, fix/<ticket>-<slug>>`
- **Commit format**: [Conventional Commits](https://www.conventionalcommits.org/) —
  `<type>(<scope>): <subject>`. Types: `feat`, `fix`, `docs`, `refactor`,
  `test`, `chore`. Body optional; explain **why** not **what**.
- **PR titles**: match commit format.
- **Tests**: `<TODO: e.g., pytest`, `npm test`, `cargo test`>. Must pass
  before requesting review.
- **Lint**: `<TODO: e.g., ruff check`, `eslint`, `cargo clippy`>. Zero
  warnings on changed files.

## Loops

Each loop below has a **Trigger**, an **Action**, and a **Stop** criterion.
The Stop clause is critical — a loop with no stop is a runaway.

### Loop 1 — Session start (READ)

- **Trigger**: agent begins a new session in this repo
- **Action**: read this AGENTS.md, then read any recent ADR under
  `docs/decisions/` created in the last 30 days
- **Stop**: agent has enough context to answer the user's first request
  without further exploration

### Loop 2 — Session end (WRITE, mechanical)

- **Trigger**: git post-commit hook fires (see `.githooks/post-commit`)
- **Action**: append commit metadata to `.wiki/sessions/YYYY-MM-DD-<sha7>.md`
  if the commit is meaningful (>5 files OR has `feat:`, `fix:`, `refactor:` prefix)
- **Stop**: hook writes one file per meaningful commit; short/trivial commits
  are ignored to avoid noise

### Loop 3 — Decision capture (WRITE, judgment)

- **Trigger**: agent + human agree on a non-trivial technical decision
  (choosing between libraries, changing an API contract, adopting a
  pattern, etc.)
- **Action**: create `docs/decisions/NNNN-<slug>.md` from the template.
  Include: Context, Decision, Consequences, Alternatives Considered.
- **Stop**: ADR is committed to `main`; no further edits without a new ADR
  that supersedes it

## Will-NEVER list (the safety rail)

Agents will NEVER:

- Commit secrets, API keys, tokens, or credentials
- Force-push to `main` or delete branches without explicit human OK
- Modify production configs, IaC, or deployment pipelines without a
  human-approved ADR
- Skip failing tests to make CI green
- Auto-merge PRs without human review
- <TODO: add repo-specific rules — e.g., "modify the database schema without
  a migration file", "touch the vendor/ directory", "change error messages
  that are documented as public API">

## Retract path

If any automation from this starter kit causes trouble, undo:

```bash
# Remove the post-commit hook
git config --unset core.hooksPath

# Remove the session log
rm -rf .wiki/

# Remove the evaluator workflow
rm .github/workflows/adr-evaluator.yml

# Keep AGENTS.md and docs/decisions/ — they're plain markdown, no automation
```

The kit is designed so nothing here is load-bearing. If it's in your way,
delete it.

## References

- [[templates/starter-kit-single-repo/README|Starter kit README]] — installation + design notes
- [[concepts/porting-loop-engineering-to-teams|Porting Loop Engineering to teams]] — the concept this kit implements
- [Michael Nygard, "Documenting Architecture Decisions"](https://cognitect.com/blog/2011/11/15/documenting-architecture-decisions) — the ADR pattern
- [Anthropic, "Getting started with loops"](https://claude.com/blog/getting-started-with-loops) — external precedent for loop-with-stop-criteria design
