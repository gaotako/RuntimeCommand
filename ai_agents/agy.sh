#!/bin/bash
# Install and configure the Antigravity CLI (`agy`).
#
# Installs Google's Antigravity CLI via the official installer script and adds
# the binary to PATH.
#
# Args
# ----
# - `--log-depth LOG_DEPTH`
#     Logging nesting depth, controls the `"=>"` prefix repetition
#     (default: `1`).
# - `--coldstart`
#     When set, installs the Antigravity CLI from scratch. Without this flag the
#     script checks for the binary and prints install instructions.
# - `--quiet`
#     When set, suppresses step-by-step log output. Only "Missing ..."
#     messages are printed.
#
# Returns
# -------
# (No-Returns)
#
# Notes
# -----
# - The CLI is installed via `curl -fsSL https://antigravity.google/cli/install.sh | bash`,
#   which places the binary at `~/.local/bin/agy`.
# - No config file is deployed. On first launch `agy` asks for a Google sign-in; on a
#   remote host or inside the container it prints a URL to open in a local browser and
#   reads back the code. Its settings live in `~/.gemini/antigravity-cli/settings.json`,
#   and `home_setup.sh` persists `~/.gemini`.
#
# Examples
# --------
# ```
# bash agy.sh --coldstart
# bash agy.sh --coldstart --log-depth 2
# bash agy.sh --quiet
# bash agy.sh
# ```
set -euo pipefail

# Resolve directory paths.
SCRIPT_DIR="$(cd "$(dirname "${0}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Source shared libraries and defaults.
source "${PROJECT_ROOT}/shutils/argparse.sh"
source "${PROJECT_ROOT}/shutils/log.sh"

# Parse arguments (may set LOG_DEPTH, COLDSTART, QUIET via argparse).
argparse_parse "$@"
[[ ${#POSITIONAL_ARGS[@]} -gt 0 ]] && set -- "${POSITIONAL_ARGS[@]}"

# Load shared defaults (provides DOCKER_HOME, MISE_INSTALL_PATH, etc.).
source "${PROJECT_ROOT}/config.sh"

# Build log indent from LOG_DEPTH.
log_make_indent "${LOG_DEPTH}"

# Resolve flags from argparse (--coldstart sets COLDSTART=1, --quiet sets QUIET=1).
COLDSTART_DEFAULT=0
COLDSTART="${COLDSTART:-${COLDSTART_DEFAULT}}"
QUIET_DEFAULT=0
QUIET="${QUIET:-${QUIET_DEFAULT}}"

# Antigravity CLI install location (default installer path).
# Check both HOST HOME and DOCKER_HOME since the script may run on the host
# but `agy` is installed inside Docker (whose HOME = DOCKER_HOME).
_agy_bin_exists() {
    [[ -f "${HOME}/.local/bin/agy" ]] \
        || [[ -f "${DOCKER_HOME}/.local/bin/agy" ]] \
        || command -v agy &>/dev/null
}
AGY_BIN="${DOCKER_HOME}/.local/bin/agy"

# Print header.
log_log "${QUIET}" "Antigravity CLI Setup"

# Install or check the Antigravity CLI.
log_log "${QUIET}" "[1/1] Checking Antigravity CLI ..."
if [[ "${COLDSTART}" -eq 1 ]]; then
    if _agy_bin_exists; then
        log_log "${QUIET}" "Antigravity CLI already installed."
    else
        log_log "${QUIET}" "Installing Antigravity CLI via official installer ..."
        curl -fsSL https://antigravity.google/cli/install.sh | bash
    fi
    # Hint to the user how to use `agy` immediately or on next session.
    AGY_BIN_DIR="$(dirname "${AGY_BIN}")"
    if [[ -d "${AGY_BIN_DIR}" && ":${PATH}:" != *":${AGY_BIN_DIR}:"* ]]; then
        echo "PATH has been added to \`rc.sh\` for future terminal sessions."
        echo "To use \`agy\` in this session, run: \`export PATH=\"${AGY_BIN_DIR}:\${PATH}\"\`."
    fi
else
    if ! _agy_bin_exists; then
        echo "Missing \`agy\`. Run \`bash ${SCRIPT_DIR}/agy.sh --coldstart\` to install."
    else
        log_log "${QUIET}" "Antigravity CLI already installed."
    fi
fi

log_log "${QUIET}" "Antigravity CLI setup complete."
