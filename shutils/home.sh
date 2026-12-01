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

# Check whether an entry name matches any of the per-home patterns.
#
# Args
# ----
# - `entry_name`
#     The entry's base name.
# - `...`
#     Glob patterns of the per-home entries.
#
# Returns
# -------
# - status
#     Zero when the name matches a pattern.
_home_is_per_home() {
    local entry_name="${1}" pattern
    shift
    for pattern in "$@"; do
        [[ "${entry_name}" == ${pattern} ]] && return 0
    done
    return 1
}

# Turn one home's dotfile directory into a real directory, merging its shared entries.
#
# A whole-directory symlink (the `_home_merge_and_symlink` layout) becomes a real
# directory seeded with a copy of each per-home entry from its old target, so no
# per-home setting is lost. A real directory has its shared entries copied into the
# persistent directory without overwriting.
#
# Args
# ----
# - `dot_dir`
#     The dotfile directory in one home (e.g. `~/.codex`).
# - `persistent_dir`
#     Absolute path to the persistent storage directory.
# - `...`
#     Glob patterns of the per-home entries.
#
# Returns
# -------
# (No-Returns)
_home_localize_dir() {
    local dot_dir="${1}" persistent_dir="${2}" entry old_target
    shift 2

    if [[ -L "${dot_dir}" ]]; then
        old_target="$(cd "${dot_dir}" 2>/dev/null && pwd -P || true)"
        rm -f "${dot_dir}"
        mkdir -p "${dot_dir}"
        for entry in "${old_target}"/* "${old_target}"/.[!.]*; do
            [[ -n "${old_target}" && -e "${entry}" ]] || continue
            if _home_is_per_home "$(basename "${entry}")" "$@"; then
                cp -Rp "${entry}" "${dot_dir}/"
            fi
        done
        return 0
    fi

    mkdir -p "${dot_dir}"
    for entry in "${dot_dir}"/* "${dot_dir}"/.[!.]*; do
        [[ -e "${entry}" || -L "${entry}" ]] || continue
        [[ -L "${entry}" && "$(readlink "${entry}")" == "${persistent_dir}/"* ]] && continue
        _home_is_per_home "$(basename "${entry}")" "$@" && continue
        cp -Rn "${entry}" "${persistent_dir}/" 2>/dev/null || true
    done
}

# Link every shared entry of the persistent directory into one home's dotfile directory.
#
# Args
# ----
# - `dot_dir`
#     The dotfile directory in one home.
# - `persistent_dir`
#     Absolute path to the persistent storage directory.
# - `...`
#     Glob patterns of the per-home entries, which are not linked.
#
# Returns
# -------
# (No-Returns)
_home_link_entries() {
    local dot_dir="${1}" persistent_dir="${2}" entry name
    shift 2

    for entry in "${persistent_dir}"/* "${persistent_dir}"/.[!.]*; do
        [[ -e "${entry}" || -L "${entry}" ]] || continue
        name="$(basename "${entry}")"
        _home_is_per_home "${name}" "$@" && continue
        [[ -L "${dot_dir}/${name}" && "$(readlink "${dot_dir}/${name}")" == "${entry}" ]] && continue
        rm -rf "${dot_dir:?}/${name}"
        ln -s "${entry}" "${dot_dir}/${name}" || echo "WARNING: Failed to symlink \`${dot_dir}/${name}\`." >&2
    done
}

# Persist a dotfile directory for Docker and host, keeping some entries per home.
#
# Unlike `_home_merge_and_symlink`, each home keeps a real directory: its shared entries
# are symlinks into the persistent directory, and the entries matching the per-home
# patterns stay local to that home. An agent then shares its sessions and rules while
# each home keeps its own config (e.g. Codex's MCP servers in `config.toml`, whose
# launchers differ between host and container). Merge priority and the passwd-home
# handling are as in `_home_merge_and_symlink`.
#
# Args
# ----
# - `dot_name`
#     The dotfile directory name (e.g., `.codex`).
# - `persistent_dir`
#     Absolute path to the persistent storage directory.
# - `...`
#     Glob patterns of the per-home entries (e.g., `config.toml`, `config.toml.*`).
#
# Returns
# -------
# (No-Returns)
#
# Notes
# -----
# - An entry the agent creates later in one home stays local to it until the next run.
_home_merge_and_link_entries() {
    local dot_name="${1}" persistent_dir="${2}" home passwd_home
    shift 2
    local homes=("${DOCKER_HOME}")
    mkdir -p "${persistent_dir}"

    [[ "${HOME}" != "${DOCKER_HOME}" ]] && homes+=("${HOME}")
    passwd_home="$(getent passwd "$(whoami)" 2>/dev/null | cut -d: -f6 || true)"
    if [[ -n "${passwd_home}" && "${passwd_home}" != "${HOME}" && "${passwd_home}" != "${DOCKER_HOME}" ]]; then
        homes+=("${passwd_home}")
    fi

    for home in "${homes[@]}"; do
        _home_localize_dir "${home}/${dot_name}" "${persistent_dir}" "$@" 2>/dev/null \
            || echo "WARNING: Failed to set up \`${home}/${dot_name}\`. You may need root to create it." >&2
    done
    for home in "${homes[@]}"; do
        [[ -d "${home}/${dot_name}" ]] || continue
        _home_link_entries "${home}/${dot_name}" "${persistent_dir}" "$@"
    done
}
