# AI Agent Rules

## Scope

- This repo is a general-purpose runtime environment, not limited to Amazon-internal use.
- Amazon-internal behavior lives in a separate overlay package built on top of this one, which overrides or adds to it.
- Never put Amazon-only defaults, tooling, or policy here (e.g. toolbox installs, ASBX credentials); defaults must work for any user.

## AI Agents

- This repo provisions exactly three agent CLIs: Claude Code (`ai_agents/claude.sh`), Codex (`ai_agents/codex.sh`), and Antigravity `agy` (`ai_agents/agy.sh`); each one's home (`~/.claude`, `~/.codex`, `~/.gemini`) is persisted by `home_setup.sh`.
- Defaults must suit a regular user of each agent outside Amazon, on macOS, a remote Linux host, or SageMaker.
- Kiro is Amazon-internal only and lives in RuntimeCommandAmazonInternal; never add it back here.
- `AGENTS.md` is a symlink to this file, so Codex and `agy` read the same rules; edit `CLAUDE.md` only.

## Multi-platform consistency rule (RuntimeCommand & extensions)

- `RuntimeCommand` targets **three platforms** (`linux/`, `macos/`, `sagemaker/`) and
  `RuntimeCommandAmazonInternal` targets **two** (`linux/`, `macos/`). When modifying
  any script that has per-platform variants, **update ALL platform copies in the same
  change** — never land a fix on one platform and leave the others stale.
- **Extract shared logic into `*_common.sh` modules.** If the same logic appears (or
  would appear) in more than one platform script, factor it into a shared file
  (`coldstart_common.sh`, `remove_common.sh`, `install_common.sh`, etc.) and have each
  platform script define only its platform hooks (e.g., `_sed_i`, `_readlink_f`,
  `_coldstart_install_extension_cmd`) then call the shared entry point. This minimises
  edit surface — a bug fix or feature change in the shared file applies to every platform
  automatically, instead of requiring N identical edits that can drift or be missed.
- Platform hooks that **must** differ across OSes (and therefore belong in the per-platform
  scripts, not in the common module):
  - `_sed_i` — macOS BSD `sed -i ''` vs Linux GNU `sed -i`.
  - `_readlink_f` — macOS needs a Python/perl fallback; Linux has `readlink -f`.
  - Docker run flags — macOS omits `-u`, `--security-opt`, `/etc/passwd` mounts;
    SageMaker omits `-u` but keeps `--security-opt`.
  - Container runtime — always use `${CONTAINER_RUNTIME}` (never hardcode `docker`);
    macOS may use `finch`.
- When adding a new script to one platform dir (e.g., `linux/remove.sh`), immediately
  add the equivalent under every other platform dir that applies. A missing counterpart
  is a bug.

## Synchronized Settings

Model and API settings exist in multiple locations. Update ALL together:
- `ai_agents/claude/settings.json` → `"model"` (template for coldstart)
- `code_server/User/settings.json` → `"claudeCode.selectedModel"` (VS Code extension)

## Host vs Container

- Host `$HOME` has `~/.toolbox/`, `~/.aim/`, `~/brazil-pkg-cache/`.
- Container home is `$DOCKER_HOME` (from `config.sh`), typically `$WORKSPACE/CodeServerDockerHome`.
- Paths in `docker exec` env vars must use `DOCKER_HOME`, not `$HOME`.
- Never run host-side validation scripts inside the container via `docker exec`.
