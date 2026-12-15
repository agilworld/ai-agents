# Ostype portable bundle - install guide

Moves the "Ostype" multi-agent Claude Code workflow to another PC (Linux or WSL, x86_64).

## Overview

`install.sh` copies agents, skills, hooks and settings into `~/.claude`, installs the `rtk` binary, and installs two plugins. After install, plain `claude` starts as Ostype (`"agent": "ostype"` in settings).

| Agent | Role |
|---|---|
| ostype | Orchestrator (main thread). Delegates everything, writes no code. |
| tylead | Research and planning (read-only). |
| tyson | Backend implementation. |
| nova | Frontend implementation. |
| marco | Critic. "Consensus" = 3 parallel marco calls with model overrides opus / sonnet / fable. |
| warden | Security tester. Runs Strix pentest CLI on a disposable copy (needs docker + strix). |
| documenter | Writes docs after tyson/nova finish. |
| auditor | Separate main-thread agent: `claude --agent auditor` for full security-audit runs. |

## What's in the bundle

| Path | Content |
|---|---|
| `agents/` | 8 agent files (list above) |
| `skills/` | 18 skills: ooda cynefin rice moscow retro premortem swot security-audit 5whys feynman issue-triage git-commit pdf xlsx docx skill-creator redteam pr-review |
| `claude/` | `CLAUDE.md`, `RTK.md` |
| `hooks/` | caveman statusline script and hooks |
| `rtk/filters.toml` | rtk output filters |
| `bin/rtk`, `bin/ARCH` | rtk static binary; `ARCH` = `x86_64` |
| `settings.template.json` | Settings with `__HOME__` placeholders |
| `install.sh` | Installer |
| `FIXES.diff` | Diff of fixes vs the original agents |

## Prerequisites

| Tool | Needed for | Check |
|---|---|---|
| Claude Code CLI + login | everything | `claude --version` |
| node | plugins, MCP | `node --version` |
| bun | hooks/tooling | `bun --version` |
| python3 >= 3.10 | TokenEconomizer | `python3 --version` |
| git | plugin clone | `git --version` |
| rsync | installer (hard requirement) | `rsync --version` |
| gh + `gh auth login` | ostype/tylead/tyson/nova/marco | `gh --version` |
| docker | Warden only | `docker info` |
| strix 1.7.x | Warden only | `strix --version` |

`install.sh` step 1 only warns about missing tools, except a missing `rsync` which aborts a real run.

## Transfer

```bash
# source PC
tar czf ostype-portable.tgz -C ~ ostype-portable
scp ostype-portable.tgz user@newpc:~/

# new PC
tar xzf ostype-portable.tgz -C ~
cd ~/ostype-portable
```

Zip, a private git repo, or a USB stick work equally; keep `install.sh` and `bin/rtk` executable (`chmod +x install.sh bin/rtk`).

## Install

Dry-run first. It prints every action and changes nothing:

```bash
./install.sh --dry-run
./install.sh              # real run
./install.sh --with-mcp   # also register caveman-shrink MCP
./install.sh --help
```

| Flag | Effect |
|---|---|
| `--dry-run` | Print actions only. |
| `--with-mcp` | Run `claude mcp add --scope user caveman-shrink -- npx -y caveman-shrink`. |
| `-h`, `--help` | Show usage. |

The script is idempotent. What it does, in order:

1. Warn about missing tools (`node bun git rsync gh docker strix claude`, python3 < 3.10).
2. Back up existing `settings.json`, `CLAUDE.md`, `RTK.md`, the 8 agent files and the 18 skill dirs to `~/.claude/backup-ostype-<timestamp>/`.
3. rtk: if not on PATH and `bin/ARCH` equals `uname -m`, copy `bin/rtk` to `~/.local/bin/rtk`. Otherwise warn. Copy `rtk/filters.toml` to `~/.config/rtk/filters.toml` (existing one saved as `filters.toml.bak-<ts>`).
4. rsync agents, skills, hooks into `~/.claude/`; copy `RTK.md`. If `~/.claude/CLAUDE.md` exists, only append `@RTK.md` (not overwritten); else copy the bundle's.
5. Render `settings.template.json` to `~/.claude/settings.json` (`__HOME__` replaced). This overwrites any existing `settings.json` (backed up in step 2).
6. Plugins (failures only warn): `claude plugin marketplace add JuliusBrussee/caveman`, `claude plugin install caveman@caveman`; clone `https://github.com/microsoft/TokenEconomizer.git` to `~/.local/share/TokenEconomizer`, add it as a marketplace, install `tokeneconomizer@tokeneconomizer`. Skipped if `claude` is missing.
7. Write `full` to `~/.claude/.caveman-active` if absent.
8. With `--with-mcp`: register caveman-shrink.

Note: `hooks/` are rsynced without a backup.

## Post-install

1. `claude` and complete login.
2. `gh auth login`.
3. Strix for Warden (skip if you do not need pentests). Details are in `agents/warden.md`: install the Strix v1.7.x binary manually (the agent expects a pinned v1.7.1 with sha256 check; upstream https://github.com/usestrix/strix, verify URL), ensure `docker info` works, and set:
   - `STRIX_LLM` (source PC uses `anthropic/claude-sonnet-5-5`)
   - `STRIX_TELEMETRY=0`
   - `STRIX_IMAGE` pinned by digest
   - `STRIX_NO_UPDATE_CHECK=1` (warden passes this itself)
   - LLM key lives in `~/.strix/cli-config.json` (never commit or share it).
4. Optional, per project: `.claude/settings.local.json` with a permission allowlist to cut prompts (global default is `permissions.defaultMode: "auto"`).

## RTK

Settings contain a PreToolUse Bash hook `rtk hook claude`. If the `rtk` binary is missing, every Bash call fails. Install rtk before using Claude with the new settings: the installer does it in step 3 (before rendering settings), but if you see the "does not match this machine" warning, install rtk yourself (upstream https://github.com/rtk-ai/rtk, verify URL; alternative `rtk init -g`) or delete the `hooks.PreToolUse` block from `~/.claude/settings.json`. Make sure `~/.local/bin` is on PATH.

## Verify checklist

- [ ] `claude --agent ostype` starts; plain `claude` also starts as Ostype.
- [ ] `/agents` lists ostype, tylead, tyson, nova, marco, warden, documenter, auditor.
- [ ] `/plugin` shows `caveman` and `tokeneconomizer` enabled.
- [ ] `/caveman-help` responds (note: caveman skills are set `off` in `skillOverrides`, see Troubleshooting).
- [ ] `/tokeneconomizer:status` responds.
- [ ] `rtk --version`
- [ ] `grep c1c8a8c1 ~/.claude/skills/security-audit/SOURCE.md`
- [ ] `gh auth status`
- [ ] `docker info && strix --version` (Warden only)

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Every Bash call errors | `rtk` not on PATH. Install it or remove the hook (see RTK). |
| "bundled rtk does not match this machine" | Not x86_64 (e.g. ARM). Build/install rtk upstream (verify URL above). |
| Plugin install WARN | Needs network and possibly a TTY. Re-run `./install.sh` or run the `claude plugin ...` commands from step 6 by hand. Skipped entirely if `claude` was not installed at run time. |
| Marco consensus fails on `fable` | The model override `fable` must be supported by your account/CLI. Use opus/sonnet only, or update Claude Code. |
| A bundled skill (docx, xlsx, pdf, skill-creator, git-commit, issue-triage, pr-review, 5whys, feynman, redteam, caveman*) does not trigger | `skillOverrides` in `~/.claude/settings.json` sets them `"off"` (mirrors the source PC config). Delete the entry or set it to `"on"`. |
| Existing settings gone | Installer overwrites `settings.json`; restore from the backup dir (below). |

## Rollback

```bash
ls ~/.claude/backup-ostype-*/
cp -a ~/.claude/backup-ostype-<ts>/. ~/.claude/
```

Backup keeps paths relative to `~/.claude`. Files that did not exist before (new agents/skills, hooks) are not removed by this; delete them manually. rtk filter backup: `~/.config/rtk/filters.toml.bak-<ts>`. Plugins: `claude plugin uninstall <name>`.

## Changes vs source agents

Applied in this bundle (see `FIXES.diff`):

- `question` tool references -> `AskUserQuestion`.
- `explore` -> `Explore`; `senior-code-engineer` and `code-tester` -> `general-purpose`.
- Marco consensus rewritten to three parallel `@agent-marco` calls with model overrides (opus, sonnet, fable).
- Removed references to missing skills `wrap`, `sixhats`, `eisenhower`, and 13 missing skill rows in tylead/tyson/nova/marco.
- Tylead's `.kilo/plans` step replaced with "return plan in report".

The source PC's `~/.claude/agents` still has the unfixed versions.

## Security-audit skill provenance

Third-party: https://github.com/cloudflare/security-audit-skill pinned at `c1c8a8c1471069fb0e188eeaff69b8e8db6564a8`, copied byte-identical. Do not run `npx skills add`; it would replace the pinned copy.

## Not included, by design

| Item | Why |
|---|---|
| `~/.claude/.credentials.json`, `~/.claude.json` | Secrets/state. Log in again. |
| gh token | Secret. `gh auth login`. |
| `~/.strix/` config | Holds LLM key. |
| rtk history DBs, session history | Local state. |
| opencode setup | Out of scope (Claude Code only). |
