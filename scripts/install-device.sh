#!/usr/bin/env bash
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
host=${LEGION_SSH_HOST:?Set LEGION_SSH_HOST to deck@your-device}
key=${LEGION_SSH_KEY:?Set LEGION_SSH_KEY to your SSH private key path}
known_hosts=${LEGION_KNOWN_HOSTS:-$HOME/.ssh/known_hosts}
ssh_options=(-i "$key" -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$known_hosts")
stage=
stage_token=$(python3 -c 'import secrets; print(secrets.token_hex(16))')
stage_created=0
backup=
mutating=0

[[ -f $key && -f $known_hosts ]] || { echo "Missing SSH key or known-hosts file" >&2; exit 1; }
for file in src/gamescope_color_control.py src/color_settings.py src/color_lut.py systemd/gamescope-saturation.service; do
    [[ -f $repo/$file ]] || { echo "Missing $file" >&2; exit 1; }
done

cleanup() {
    if (( stage_created )) && [[ $stage =~ ^/home/deck/\.local/share/legion-color-control/staging/$stage_token\.[A-Za-z0-9]{8}$ ]]; then
        ssh "${ssh_options[@]}" "$host" "[[ -d '$stage' && ! -L '$stage' && \$(realpath -e '$stage') == '$stage' ]] && rm -rf -- '$stage'" || true
    fi
}
failed() {
    local code=$?
    trap - ERR
    if (( mutating )); then
        echo "Installation failed; restoring backup $backup" >&2
        if ! "$repo/scripts/rollback-device.sh" "$backup"; then
            echo "Automatic rollback failed. Retry: $repo/scripts/rollback-device.sh $backup" >&2
        fi
    fi
    exit "$code"
}
trap cleanup EXIT
trap failed ERR

preflight_paths() {
    ssh "${ssh_options[@]}" "$host" 'bash -s' <<'REMOTE'
set -euo pipefail
[[ $HOME == /home/deck ]] || { echo "Unexpected remote home: $HOME" >&2; exit 1; }
parents=(
    "$HOME/.local/bin"
    "$HOME/.config/systemd/user"
    "$HOME/.local/share/gamescope"
    "$HOME/.config/legion-color-control"
    "$HOME/.local/share/legion-color-control/staging"
    "$HOME/.local/share/legion-color-control/backups"
)
for path in "${parents[@]}"; do
    [[ $(realpath -m -- "$path") == "$path" ]] || { echo "Symlinked destination parent: $path" >&2; exit 1; }
    ancestor=$path
    while [[ ! -e $ancestor && ! -L $ancestor ]]; do
        ancestor=$(dirname "$ancestor")
    done
    [[ -d $ancestor && ! -L $ancestor && -w $ancestor ]] || {
        echo "Unwritable or non-directory ancestor: $ancestor" >&2
        exit 1
    }
done
REMOTE
}

preflight_paths
stage_candidate=$(ssh "${ssh_options[@]}" "$host" "umask 077; base=\"\$HOME/.local/share/legion-color-control/staging\"; mkdir -p \"\$base\"; [[ \$(realpath -e \"\$base\") == \"\$base\" ]] && mktemp -d \"\$base/$stage_token.XXXXXXXX\"")
[[ $stage_candidate =~ ^/home/deck/\.local/share/legion-color-control/staging/$stage_token\.[A-Za-z0-9]{8}$ ]] || {
    echo "Unexpected stage path: $stage_candidate" >&2
    exit 1
}
stage=$stage_candidate
stage_created=1
tar -C "$repo" -cf - src/gamescope_color_control.py src/color_settings.py src/color_lut.py systemd/gamescope-saturation.service |
    ssh "${ssh_options[@]}" "$host" "tar -xf - -C '$stage'"

backup=$(ssh "${ssh_options[@]}" "$host" "bash -s -- '$stage'" <<'REMOTE'
set -euo pipefail
stage=$1
for file in src/gamescope_color_control.py src/color_settings.py src/color_lut.py systemd/gamescope-saturation.service; do
    [[ -f $stage/$file && ! -L $stage/$file ]] || exit 1
done
unit=gamescope-saturation.service
enabled=$(systemctl --user is-enabled "$unit" || true)
active=$(systemctl --user is-active "$unit" || true)
[[ $enabled == enabled || $enabled == disabled ]] || { echo "Unsupported unit file state: $enabled" >&2; exit 1; }
[[ $active == active || $active == inactive ]] || { echo "Unsupported service state: $active" >&2; exit 1; }
base="$HOME/.local/share/legion-color-control/backups"
[[ $(realpath -m "$base") == "$base" ]] || { echo "Symlinked backup parent: $base" >&2; exit 1; }
mkdir -p "$base"
[[ $(realpath -e "$base") == "$base" ]] || exit 1
backup=$(mktemp -d "$base/$(date -u +%Y%m%dT%H%M%SZ).XXXXXXXX")
mkdir "$backup/files"
printf '%s\n' "$enabled" > "$backup/enabled"
printf '%s\n' "$active" > "$backup/active"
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
for i in "${!keys[@]}"; do
    key=${keys[$i]}
    path=${paths[$i]}
    if [[ -e $path || -L $path ]]; then
        [[ -f $path && ! -L $path ]] || { echo "Unsupported existing target: $path" >&2; exit 1; }
        cp -a -- "$path" "$backup/files/$key"
        cmp "$path" "$backup/files/$key"
        printf 'present\n' > "$backup/$key.state"
        sha256sum "$backup/files/$key" | cut -d' ' -f1 > "$backup/$key.sha256"
    else
        printf 'absent\n' > "$backup/$key.state"
    fi
done
for i in "${!keys[@]}"; do
    if [[ $(cat "$backup/${keys[$i]}.state") == present ]]; then
        cmp "${paths[$i]}" "$backup/files/${keys[$i]}"
    fi
done
touch "$backup/complete"
echo "Backup: $backup" >&2
if [[ -f $backup/files/lut ]]; then
    echo "Original LUT SHA256: $(cat "$backup/lut.sha256")" >&2
fi
printf '%s\n' "$backup"
REMOTE
)
[[ $backup =~ ^/home/deck/\.local/share/legion-color-control/backups/[0-9]{8}T[0-9]{6}Z\.[A-Za-z0-9]+$ ]] || { echo "Unexpected backup path: $backup" >&2; exit 1; }

preflight_paths
mutating=1
ssh "${ssh_options[@]}" "$host" "bash -s -- '$stage' '$backup'" <<'REMOTE'
set -euo pipefail
stage=$1
backup=$2
unit=gamescope-saturation.service
[[ -f $backup/complete ]] || exit 1
was_active=$(cat "$backup/active")
if [[ $was_active == active ]]; then
    systemctl --user stop "$unit"
fi
mkdir -p "$HOME/.local/bin" "$HOME/.config/systemd/user" "$HOME/.config/legion-color-control"
install -m 0755 "$stage/src/gamescope_color_control.py" "$HOME/.local/bin/gamescope-saturation"
install -m 0644 "$stage/src/color_settings.py" "$HOME/.local/bin/color_settings.py"
install -m 0644 "$stage/src/color_lut.py" "$HOME/.local/bin/color_lut.py"
install -m 0644 "$stage/systemd/gamescope-saturation.service" "$HOME/.config/systemd/user/gamescope-saturation.service"
systemctl --user daemon-reload
cmp "$stage/src/gamescope_color_control.py" "$HOME/.local/bin/gamescope-saturation"
cmp "$stage/src/color_settings.py" "$HOME/.local/bin/color_settings.py"
cmp "$stage/src/color_lut.py" "$HOME/.local/bin/color_lut.py"
cmp "$stage/systemd/gamescope-saturation.service" "$HOME/.config/systemd/user/gamescope-saturation.service"
if [[ $was_active == active ]]; then
    systemctl --user start "$unit"
    sleep 3
    systemctl --user is-active --quiet "$unit"
fi
[[ $(systemctl --user is-enabled "$unit" || true) == "$(cat "$backup/enabled")" ]]
REMOTE

mutating=0
echo "User service installed. Backup: $backup"
echo "Rollback: $repo/scripts/rollback-device.sh $backup"
