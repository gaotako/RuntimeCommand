#!/bin/bash
# Persistent home directory helpers.
#
# Provides `_home_merge_and_symlink`, which `home_setup.sh` uses for every
# persisted dotfile directory, and which overlay packages reuse to persist
# their own (e.g. `.kiro` in RuntimeCommandAmazonInternal).
#
# The caller must set `DOCKER_HOME` (from `config.sh`) before calling it.
#
# Args
# ----
# (No-Args)
#
# Returns
# -------
# (No-Returns)

# Prevent redundant sourcing.
[[ ${_SHUTILS_HOME_SH_LOADED:-0} -eq 1 ]] && return
_SHUTILS_HOME_SH_LOADED=1

# Merge and symlink a credential directory for both Docker and host.
#
# Copies content from Docker home and host home into the persistent
# target (host wins on conflicts), then replaces both with symlinks.
# Merge priority (high to low): host > Docker > persistent.
#
# Also handles the passwd-home directory (the home path from /etc/passwd
# via getpwuid), which may differ from $HOME inside Docker containers.
# Tools like SSH use getpwuid() to resolve the home directory, so symlinks
# must exist there as well.
#
# Args
# ----
# - `dot_name`
#     The dotfile directory name (e.g., `.ssh`, `.aws`, `.midway`).
# - `persistent_dir`
#     Absolute path to the persistent storage directory.
#
# Returns
# -------
# (No-Returns)
_home_merge_and_symlink() {
    mkdir -p "${2}"

    if [[ ! -L "${DOCKER_HOME}/${1}" ]] && [[ -d "${DOCKER_HOME}/${1}" ]]; then
        cp -rn "${DOCKER_HOME}/${1}/"* "${2}/" 2>/dev/null || true
    fi

    if [[ "${HOME}" != "${DOCKER_HOME}" ]] && [[ ! -L "${HOME}/${1}" ]] && [[ -d "${HOME}/${1}" ]]; then
        cp -rn "${HOME}/${1}/"* "${2}/" 2>/dev/null || true
    fi

    rm -rf "${DOCKER_HOME}/${1}"
    ln -s "${2}" "${DOCKER_HOME}/${1}" || echo "WARNING: Failed to symlink \`${DOCKER_HOME}/${1}\`." >&2

    if [[ "${HOME}" != "${DOCKER_HOME}" ]]; then
        rm -rf "${HOME}/${1}"
        ln -s "${2}" "${HOME}/${1}" || echo "WARNING: Failed to symlink \`${HOME}/${1}\`." >&2
    fi

    # Handle passwd-home: SSH and other tools use getpwuid() to resolve the
    # home directory, which reads from /etc/passwd rather than $HOME. Inside
    # Docker containers the passwd-home may differ from both $HOME and
    # DOCKER_HOME (e.g., /etc/passwd is mounted from the host).
    local PASSWD_HOME
    PASSWD_HOME="$(getent passwd "$(whoami)" 2>/dev/null | cut -d: -f6 || true)"
    if [[ -n "${PASSWD_HOME}" && "${PASSWD_HOME}" != "${HOME}" && "${PASSWD_HOME}" != "${DOCKER_HOME}" ]]; then
        if [[ ! -L "${PASSWD_HOME}/${1}" || "$(readlink "${PASSWD_HOME}/${1}" 2>/dev/null)" != "${2}" ]]; then
            rm -rf "${PASSWD_HOME}/${1}" 2>/dev/null || true
            ln -s "${2}" "${PASSWD_HOME}/${1}" 2>/dev/null || echo "WARNING: Failed to symlink \`${PASSWD_HOME}/${1}\` (passwd-home). You may need root to create it." >&2
        fi
    fi
}
