#!/bin/bash
# Report which explicitly installed apps in the code-server container are out of date.
#
# Compares what the running container (and its image) has against the latest upstream
# release, for four groups: the image installs from the `Dockerfile` (code-server, mise,
# AWS CLI), the agent CLIs `ai_agents/*.sh` install into the Docker home (Claude Code,
# Codex, `agy`), the image's upgradable Ubuntu packages, and the runtimes mise manages.
# It only reports; nothing is updated.
#
# Args
# ----
# - `--log-depth LOG_DEPTH`
#     Logging nesting depth, controls the `"=>"` prefix repetition
#     (default: `1`).
#
# Returns
# -------
# (No-Returns)
#
# Notes
# -----
# - Run on the host, with the container running. The Ubuntu check runs `apt-get update`
#   in a throwaway container from the image, never in the running one.
# - Versions compare on their first three numeric parts, so a vendor build such as
#   `2.1.330.1791` is compared as `2.1.330` against the public release.
# - `build.sh` reloads the saved image tar unless `FORCE_BUILD=1`, so image installs stay at
#   the version of the last forced build until the next one.
#
# Examples
# --------
# ```
# bash update_check.sh
# ```
set -euo pipefail

# Resolve directory paths.
SCRIPT_DIR="$(cd "$(dirname "${0}")" && pwd)"

# Source shared libraries and defaults.
source "${SCRIPT_DIR}/shutils/argparse.sh"
source "${SCRIPT_DIR}/shutils/log.sh"

# Parse arguments (may set LOG_DEPTH via argparse).
argparse_parse "$@"
[[ ${#POSITIONAL_ARGS[@]} -gt 0 ]] && set -- "${POSITIONAL_ARGS[@]}"

# Load shared defaults (provides CONTAINER_RUNTIME, CONTAINER_NAME, DOCKER_HOME, etc.).
source "${SCRIPT_DIR}/config.sh"

# Build log indent from LOG_DEPTH.
log_make_indent "${LOG_DEPTH}"

# Run a command in the running container as its user, with the Docker home as `HOME`.
#
# Args
# ----
# - `...`
#     The command and its arguments.
#
# Returns
# -------
# - stdout
#     The command's output; empty when it fails.
_uc_exec() {
    "${CONTAINER_RUNTIME}" exec -e "HOME=${DOCKER_HOME}" "${CONTAINER_NAME}" "$@" 2>/dev/null || true
}

# Extract the first `x.y.z` version from a text.
#
# Args
# ----
# - `text`
#     Any version output, e.g. `aws-cli/2.35.12 Python/3.14.5`.
#
# Returns
# -------
# - stdout
#     The version, or nothing when the text has none.
_uc_semver() {
    printf '%s\n' "${1}" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true
}

# Read the tag a GitHub repository's `releases/latest` page redirects to.
#
# Uses the web redirect rather than the REST API, whose unauthenticated limit is shared by
# every host behind the same address.
#
# Args
# ----
# - `repo`
#     The `owner/name` of the repository.
#
# Returns
# -------
# - stdout
#     The latest release tag, without a leading `v`.
_uc_github_latest() {
    curl -fsSI --max-time 20 "https://github.com/${1}/releases/latest" 2>/dev/null \
        | tr -d '\r' | sed -n 's|^[Ll]ocation: .*/releases/tag/v\{0,1\}||p' | head -1 || true
}

# Read the `latest` version of an npm package.
#
# Args
# ----
# - `package`
#     The package name, e.g. `@openai/codex`.
#
# Returns
# -------
# - stdout
#     The version.
_uc_npm_latest() {
    curl -fsSL --max-time 20 "https://registry.npmjs.org/${1}/latest" 2>/dev/null \
        | sed -n 's/.*"version":"\([^"]*\)".*/\1/p' | head -1 || true
}

# Read the newest AWS CLI v2 version from its changelog.
#
# Args
# ----
# (No-Args)
#
# Returns
# -------
# - stdout
#     The version.
_uc_aws_latest() {
    curl -fsSL --max-time 20 "https://raw.githubusercontent.com/aws/aws-cli/v2/CHANGELOG.rst" 2>/dev/null \
        | sed -n '/^[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*$/{p;q;}' || true
}

# Read the latest `agy` version from the release manifest its installer uses.
#
# Args
# ----
# - `arch`
#     The container's `uname -m`.
#
# Returns
# -------
# - stdout
#     The version.
_uc_agy_latest() {
    local platform="linux_amd64"
    [[ "${1}" == "aarch64" || "${1}" == "arm64" ]] && platform="linux_arm64"
    curl -fsSL --max-time 20 \
        "https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/${platform}.json" 2>/dev/null \
        | sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1 || true
}

# Print one report row comparing an installed version with the latest one.
#
# Args
# ----
# - `name`
#     The app name.
# - `installed`
#     The installed version output (raw; may be empty).
# - `latest`
#     The latest upstream version (may be empty).
#
# Returns
# -------
# - stdout
#     One aligned row; the status is `ok`, `UPDATE`, `missing` or `unknown`.
_uc_row() {
    local name="${1}" installed latest="${3}" status
    installed="$(_uc_semver "${2}")"
    if [[ -z "${installed}" ]]; then
        status="missing"
    elif [[ -z "${latest}" ]]; then
        status="unknown"
    elif [[ "$(printf '%s\n%s\n' "${installed}" "$(_uc_semver "${latest}")" | sort -V | tail -1)" == "${installed}" ]]; then
        status="ok"
    else
        status="UPDATE"
    fi
    printf '  %-12s %-16s %-16s %s\n' "${name}" "${installed:--}" "${latest:--}" "${status}"
}

# Find an agent CLI in the Docker home and print its `--version` output.
#
# Args
# ----
# - `name`
#     The CLI's binary name.
#
# Returns
# -------
# - stdout
#     The version output, or nothing when the CLI is not installed.
_uc_agent_version() {
    local candidate
    for candidate in "${DOCKER_HOME}/.local/bin/${1}" \
        "${XDG_DATA_HOME}/mise/installs/node/${MISE_NODE_VERSION}/bin/${1}"; do
        if "${CONTAINER_RUNTIME}" exec "${CONTAINER_NAME}" test -x "${candidate}" 2>/dev/null; then
            _uc_exec "${candidate}" --version | head -1
            return 0
        fi
    done
}

if ! "${CONTAINER_RUNTIME}" ps --format '{{.Names}}' | grep -Fxq "${CONTAINER_NAME}"; then
    echo "ERROR: Container \`${CONTAINER_NAME}\` is not running; start it with the platform wrapper first." >&2
    exit 1
fi

IMAGE_CREATED="$("${CONTAINER_RUNTIME}" image inspect "${IMAGE_NAME}:${IMAGE_TAG}" --format '{{.Created}}' 2>/dev/null | cut -c1-10 || true)"
CONTAINER_ARCH="$(_uc_exec uname -m)"

log_log 0 "Update check for \`${CONTAINER_NAME}\` (image ${IMAGE_NAME}:${IMAGE_TAG}, built ${IMAGE_CREATED:-unknown})"
printf '  %-12s %-16s %-16s %s\n' "APP" "INSTALLED" "LATEST" "STATUS"

log_log 0 "Image installs (Dockerfile; update with \`FORCE_BUILD=1 bash build.sh --build\`, then recreate the container)"
_uc_row "code-server" "$(_uc_exec code-server --version | head -1)" "$(_uc_github_latest coder/code-server)"
_uc_row "mise" "$(_uc_exec mise --version | head -1)" "$(_uc_github_latest jdx/mise)"
_uc_row "aws-cli" "$(_uc_exec aws --version)" "$(_uc_aws_latest)"

log_log 0 "Agent CLIs (ai_agents/*.sh, in the Docker home)"
_uc_row "claude" "$(_uc_agent_version claude)" "$(_uc_npm_latest @anthropic-ai/claude-code)"
_uc_row "codex" "$(_uc_agent_version codex)" "$(_uc_npm_latest @openai/codex)"
_uc_row "agy" "$(_uc_agent_version agy)" "$(_uc_agy_latest "${CONTAINER_ARCH}")"

log_log 0 "Ubuntu packages (image; fixed by the same forced rebuild)"
UPGRADABLE="$("${CONTAINER_RUNTIME}" run --rm --user 0 --entrypoint /bin/sh "${IMAGE_NAME}:${IMAGE_TAG}" -c \
    'apt-get update -qq >/dev/null 2>&1 && apt list --upgradable 2>/dev/null | grep -c "upgradable from"' 2>/dev/null || true)"
echo "  ${UPGRADABLE:-unknown} upgradable package(s)"

log_log 0 "mise runtimes, within their pinned versions (update with \`mise upgrade\`; newer majors: \`mise outdated --bump\`)"
MISE_OUTDATED="$(_uc_exec mise outdated)"
if [[ -n "${MISE_OUTDATED}" ]]; then
    printf '%s\n' "${MISE_OUTDATED}" | sed 's/^/  /'
else
    echo "  all up to date"
fi
