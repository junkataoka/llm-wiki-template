---
title: "notes-md — LLM Wiki"
description: "Human-facing tour of the self-growing LLM Wiki. Complements AGENTS.md."
author: your-name
tags:
  - meta
  - readme
created: "2026-07-04T15:00"
updated: "2026-10-27T16:30"
---

# notes-md — LLM Wiki

Personal, git-backed **single source of truth for notes** that grows itself.
Humans write raw notes; Copilot sessions distill learnings into `sessions/`,
`projects/` and `concepts/`; scheduled jobs keep it synced, checked, and
improving. [AGENTS.md](AGENTS.md) is the full schema (≈90 lines).

## Start here

| want | open |
|---|---|
| what needs attention | `.inbox/report.md` (or `.scripts/wiki_maintain.sh --print`) |
| what happened lately | `sessions/` (newest first), `retro/` |
| a repo's context | `projects/<repo>.md` |
| reusable patterns | `concepts/README.md` |

## Everyday use

```bash
.scripts/save_session.sh <slug>          # curated note for this session
.scripts/create_concept.sh <slug>        # promote a recurring theme
.scripts/wiki_maintain.sh --print        # refresh + show the report
.scripts/wiki_autocommit.sh              # sync notes to git now
.scripts/install_schedules.sh --status   # scheduled jobs + health
```

## Automation

- **Copilot hooks** (`~/.copilot/hooks/llm-wiki.json`): `sessionStart` injects context
  and registers the session ID in the local, Git-ignored `.audit/pending-sessions/`
  directory. `sessionEnd` autosaves and refreshes the project page.
- **Missed saves:** Before staging notes, nightly and manual sync check registered
  sessions idle for at least an hour. If no note has that session ID, sync saves
  the latest checkpoint or, after at least three human prompts by default, a
  transcript digest. This can include an open session. `--dry-run` skips recovery.
- **launchd** (`install_schedules.sh --install`): nightly 23:30 digest + git
  sync; weekly Sun 03:00 maintenance report. Missed runs fire on wake.
- **GitHub Actions** (`.github/workflows/wiki-evolve.md`, gh-aw): monthly draft
  PR with the retro, concept promotions, and schema tweaks. Merge = accept.
  Recompile after edits: `gh aw compile wiki-evolve`.

Every local job is wrapped by `wiki_heartbeat.sh`; failures surface at the next
Copilot session start and in the report.

## Share with someone

`.scripts/export_template.sh <dest>` creates a clean git repo containing only
the machinery (no notes, owner name scrubbed) plus a `SETUP.md`. The recipient
clones it to `~/notes-md` and runs `.scripts/setup.sh`.
