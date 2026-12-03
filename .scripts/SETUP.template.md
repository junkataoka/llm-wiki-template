# Setup — LLM Wiki (≈10 min, macOS)

A git-backed notes vault that GitHub Copilot CLI reads at the start of every
session and writes to at the end. Schema: [AGENTS.md](AGENTS.md).
Daily use: [README.md](README.md).

## 1. Prerequisites

```bash
brew install git jq gh python3
gh auth login
# GitHub Copilot CLI: https://docs.github.com/copilot/how-tos/set-up/install-copilot-cli
```

## 2. Make your own private copy and clone it to `~/notes-md`

Your copy will hold your work notes, so keep it **private**. Don't push notes to the template.

```bash
gh repo create <you>/notes-md --private --template junkataoka/llm-wiki-template
git clone https://github.com/<you>/notes-md ~/notes-md   # hooks expect this path
```

## 3. Install

```bash
~/notes-md/.scripts/setup.sh
```

This does four things:

- Sets `author:` in the note templates to your username. To use another name, run `WIKI_AUTHOR=name setup.sh`.
- Registers the Copilot hooks in `~/.copilot/hooks/llm-wiki.json`.
- Installs the git hooks for the wiki repo. To also refresh project pages from every repo you commit in, add `--global-git-hooks`.
- Installs the scheduled jobs (launchd): nightly 23:30 digest + git sync, and a weekly Sunday 03:00 report.

## 4. Check it works

```bash
~/notes-md/.scripts/install_schedules.sh --status   # both jobs listed
copilot                                              # new session shows wiki context
~/notes-md/.scripts/wiki_maintain.sh --print         # report
```

## Optional

- **Tell the agent about the wiki.** Paste the "LLM Wiki" section below into `~/.copilot/copilot-instructions.md`:

  ```markdown
  # LLM Wiki
  A local wiki lives at `~/notes-md/` (schema: `~/notes-md/AGENTS.md`).
  Before non-trivial work: `grep -rli "<keyword>" ~/notes-md/{sessions,concepts,projects}/`.
  After substantive work: `~/notes-md/.scripts/save_session.sh <kebab-slug>`.
  "wiki report" → `~/notes-md/.scripts/wiki_maintain.sh --print`.
  ```

- **Push with a specific `gh` account.** Run `export WIKI_GH_USER=<github-login>` (the default is your macOS username, falling back to plain `git push`).
- **Monthly self-improvement PR.** `.github/workflows/wiki-evolve.md` needs the `gh aw` extension and a Copilot token secret. Skip it if you don't need it.

## Uninstall

```bash
~/notes-md/.scripts/install_schedules.sh --uninstall
~/notes-md/.scripts/install_global_hooks.sh --uninstall
git -C ~/notes-md config --unset core.hooksPath
```
