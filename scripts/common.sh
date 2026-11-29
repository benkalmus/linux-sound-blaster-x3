#!/usr/bin/env bash
# Shared helpers for the install and revert scripts.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../config.conf
source "$REPO/config.conf"

USER_NAME=${SUDO_USER:-$USER}
USER_UID=$(id -u "$USER_NAME")
USER_HOME=$(getent passwd "$USER_NAME" | cut -d: -f6)

SDDM_HOME=
SDDM_UID=
if getent passwd sddm >/dev/null 2>&1; then
    SDDM_HOME=$(getent passwd sddm | cut -d: -f6)
    SDDM_UID=$(id -u sddm)
fi

MANIFEST_DIR=/var/lib/linux-sound-blaster-x3
MANIFEST=

SDDM_AUDIO_UNITS=(
    pipewire.service
    pipewire.socket
    pipewire-pulse.service
    pipewire-pulse.socket
    wireplumber.service
    filter-chain.service
)

require_root() {
    [[ $EUID -eq 0 ]] || { echo "Run: sudo make $1" >&2; exit 1; }
}

log() {
    printf '==> %s\n' "$*"
}

# as_user [--user NAME] runs the command as NAME with that user's runtime dir.
as_user() {
    local user=$USER_NAME
    if [[ ${1:-} == --user ]]; then
        user=$2
        shift 2
    fi
    if [[ $EUID -eq 0 ]]; then
        runuser -u "$user" -- env XDG_RUNTIME_DIR="/run/user/$(id -u "$user")" "$@"
    else
        "$@"
    fi
}

start_manifest() {
    install -d "$MANIFEST_DIR"
    MANIFEST="$MANIFEST_DIR/$1.manifest"
    : > "$MANIFEST"
}

record() {
    printf '%s\n' "$*" >> "$MANIFEST"
}

backup() {
    local dest=$1
    if [[ -e $dest && ! -L $dest ]]; then
        local bak
        bak="$dest.bak.$(date +%Y%m%d-%H%M%S)"
        mv "$dest" "$bak"
    fi
}

link_config() {
    local src=$1
    local dest=$2
    backup "$dest"
    ln -snf "$src" "$dest"
    record "linked $dest"
}

render() {
    local src=$1
    local dest=$2
    local mode=${3:-644}
    local tmp
    tmp=$(mktemp "$(dirname "$dest")/.render.XXXXXX")
    sed \
        -e "s|@HOST_ADDR@|$HOST_ADDR|g" \
        -e "s|@SENDER_NAME@|$SENDER_NAME|g" \
        -e "s|@VBAN_PORT@|$VBAN_PORT|g" \
        -e "s|@VBAN_PORT_WINDOWS@|$VBAN_PORT_WINDOWS|g" \
        -e "s|@X3_SINK@|$X3_SINK|g" \
        -e "s|@CARD_ID@|$CARD_ID|g" \
        -e "s|@USER_NAME@|$USER_NAME|g" \
        -e "s|@USER_UID@|$USER_UID|g" \
        "$src" > "$tmp"
    chmod "$mode" "$tmp"
    backup "$dest"
    mv "$tmp" "$dest"
    record "rendered $dest"
}

copy_file() {
    local src=$1
    local dest=$2
    local mode=${3:-644}
    backup "$dest"
    install -m "$mode" "$src" "$dest"
    record "copied $dest"
}

enable_unit() {
    local unit=$1
    if systemctl is-enabled --quiet "$unit"; then
        systemctl enable --now "$unit"
        record "unit-was-enabled $unit"
    else
        systemctl enable --now "$unit"
        record "unit-enabled $unit"
    fi
}

revert_manifest() {
    local target=$1
    local manifest="$MANIFEST_DIR/$target.manifest"
    if [[ ! -f $manifest ]]; then
        echo "No manifest for $target. Nothing to revert."
        return
    fi
    while read -r kind a rest; do
        case $kind in
            unit-enabled)
                systemctl disable --now "$a" || true
                ;;
            unit-started)
                systemctl stop "$a" || true
                ;;
            unit-was-enabled)
                : # the unit existed before the install; leave it alone
                ;;
            masked-user)
                as_user --user "$a" systemctl --user unmask "$rest" || true
                ;;
            linked|rendered|copied)
                local bak
                bak=$(ls -1t "$a".bak.* 2>/dev/null | head -1 || true)
                if [[ -n $bak ]]; then
                    mv "$bak" "$a"
                else
                    rm -f "$a"
                fi
                ;;
        esac
    done < <(tac "$manifest")
    rm -f "$manifest"
}
