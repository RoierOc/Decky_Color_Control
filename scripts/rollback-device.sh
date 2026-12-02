#!/usr/bin/env bash
set -euo pipefail

backup=${1:-}
[[ $backup =~ ^/home/deck/\.local/share/legion-color-control/backups/[0-9]{8}T[0-9]{6}Z\.[A-Za-z0-9]+$ ]] || {
    echo "Usage: $0 /home/deck/.local/share/legion-color-control/backups/TIMESTAMP.SUFFIX" >&2
    exit 2
}
host=${LEGION_SSH_HOST:?Set LEGION_SSH_HOST to deck@your-device}
key=${LEGION_SSH_KEY:?Set LEGION_SSH_KEY to your SSH private key path}
known_hosts=${LEGION_KNOWN_HOSTS:-$HOME/.ssh/known_hosts}
ssh_options=(-i "$key" -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$known_hosts")
[[ -f $key && -f $known_hosts ]] || { echo "Missing SSH key or known-hosts file" >&2; exit 1; }

ssh "${ssh_options[@]}" "$host" "bash -s -- '$backup'" <<'REMOTE'
set -euo pipefail
backup=$1
[[ $HOME == /home/deck ]] || { echo "Unexpected remote home: $HOME" >&2; exit 1; }
base="$HOME/.local/share/legion-color-control/backups"
[[ $backup =~ ^/home/deck/\.local/share/legion-color-control/backups/[0-9]{8}T[0-9]{6}Z\.[A-Za-z0-9]+$ ]] || exit 1
for directory in "$base" "$backup" "$backup/files"; do
    [[ -d $directory && ! -L $directory && $(realpath -e -- "$directory") == "$directory" ]] || {
        echo "Unsafe or missing backup directory: $directory" >&2
        exit 1
    }
done
for file in complete enabled active; do
    [[ -f $backup/$file && ! -L $backup/$file ]] || { echo "Missing backup metadata: $file" >&2; exit 1; }
done
enabled=$(cat "$backup/enabled")
active=$(cat "$backup/active")
[[ $enabled == enabled || $enabled == disabled ]] || exit 1
[[ $active == active || $active == inactive ]] || exit 1
keys=(daemon unit lut settings_module lut_module settings status)
paths=(
    "$HOME/.local/bin/gamescope-saturation"
    "$HOME/.config/systemd/user/gamescope-saturation.service"
    "$HOME/.local/share/gamescope/saturation-200.cube"
    "$HOME/.local/bin/color_settings.py"
    "$HOME/.local/bin/color_lut.py"
    "$HOME/.config/legion-color-control/settings.json"
    "$HOME/.config/legion-color-control/status.json"
)
for key in "${keys[@]}"; do
    [[ -f $backup/$key.state && ! -L $backup/$key.state ]] || exit 1
    state=$(cat "$backup/$key.state")
    [[ $state == present || $state == absent ]] || exit 1
    if [[ $state == present ]]; then
        [[ -f $backup/files/$key && ! -L $backup/files/$key ]] || exit 1
        [[ -f $backup/$key.sha256 && ! -L $backup/$key.sha256 ]] || exit 1
        [[ $(sha256sum "$backup/files/$key" | cut -d' ' -f1) == "$(cat "$backup/$key.sha256")" ]] || {
            echo "Backup checksum mismatch: $key" >&2
            exit 1
        }
    fi
done
for path in "${paths[@]}"; do
    if [[ -e $path || -L $path ]]; then
        [[ -f $path || -L $path ]] || { echo "Unsupported current target: $path" >&2; exit 1; }
    fi
    parent=$(dirname "$path")
    [[ $(realpath -m "$parent") == "$parent" ]] || { echo "Symlinked target parent: $parent" >&2; exit 1; }
    while [[ ! -e $parent ]]; do
        parent=$(dirname "$parent")
    done
    [[ -d $parent && -w $parent ]] || { echo "Unwritable target parent: $parent" >&2; exit 1; }
done
unit=gamescope-saturation.service
systemctl --user stop "$unit"
for i in "${!keys[@]}"; do
    key=${keys[$i]}
    path=${paths[$i]}
    rm -f -- "$path"
    if [[ $(cat "$backup/$key.state") == present ]]; then
        mkdir -p "$(dirname "$path")"
        cp -a -- "$backup/files/$key" "$path"
    fi
done
systemctl --user daemon-reload
if [[ $enabled == enabled ]]; then
    systemctl --user enable "$unit"
else
    systemctl --user disable "$unit"
fi
if [[ $active == active ]]; then
    systemctl --user start "$unit"
    systemctl --user is-active --quiet "$unit"
else
    [[ $(systemctl --user is-active "$unit" || true) == inactive ]]
fi
[[ $(systemctl --user is-enabled "$unit" || true) == "$enabled" ]]
for i in "${!keys[@]}"; do
    key=${keys[$i]}
    path=${paths[$i]}
    if [[ $(cat "$backup/$key.state") == present ]]; then
        cmp "$backup/files/$key" "$path"
    else
        [[ ! -e $path && ! -L $path ]]
    fi
done
echo "Restored $backup ($enabled, $active)"
REMOTE
