#!/usr/bin/env bash
# Check the installed state. Read-only.
set -euo pipefail
source "$(dirname "$0")/common.sh"

require_root doctor

log "card"
as_user pactl list cards short 2>/dev/null | grep -i creative || echo "not found"
log "sinks"
as_user pactl list short sinks 2>/dev/null
log "default sink"
as_user pactl info 2>/dev/null | grep "Default Sink" || true
log "expected output"
as_user pactl list short sinks 2>/dev/null | grep -F "$X3_SINK" || echo "missing: $X3_SINK"
log "speaker volume"
amixer -c "$CARD_ID" cget numid=13 2>/dev/null | sed -n "3p" || true
log "links"
as_user pw-link -l 2>/dev/null | grep -A1 "unified-upmix-output" || true
log "vban receivers"
ls /etc/pipewire/pipewire.conf.d/vban-recv*.conf 2>/dev/null || echo "no configs"
as_user pw-cli ls Node 2>/dev/null | grep -E 'node.name = "vban-receiver' || echo "no nodes"
log "units"
systemctl is-active alsa-restore-delayed.timer 2>/dev/null || true

log "greeter audio"
if [[ -z $SDDM_HOME ]]; then
    echo "sddm user not found; no greeter audio to mask"
else
    mask_ok=1
    for unit in "${SDDM_AUDIO_UNITS[@]}"; do
        state=$(as_user --user sddm systemctl --user is-enabled "$unit" 2>/dev/null || true)
        if [[ $state != masked && ! -L "$SDDM_HOME/.config/systemd/user/$unit" ]]; then
            echo "warn: sddm $unit is ${state:-unknown}"
            mask_ok=0
        fi
    done
    if [[ $mask_ok -eq 1 ]]; then
        echo "ok: all sddm audio units are masked"
    fi
    as_user --user sddm systemctl --user is-active pipewire.service 2>/dev/null || true
    ps -eo user,pid,cmd | grep -E '^sddm +.*(pipewire|wireplumber)' || true
fi
