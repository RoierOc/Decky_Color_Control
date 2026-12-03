# Legion Color Control

Decky plugin for global SDR color control on the Lenovo Legion Go S, with brightness, contrast, saturation, gamma, and individual RGB gain controls in SteamOS Gaming Mode.

![Legion Color Control panel in SteamOS Gaming Mode showing saturation, brightness, contrast, gamma, and red gain](docs/images/gaming-mode.png)

## What it does

The Decky panel saves your settings locally. A systemd user service generates a 17×17×17 color lookup table and applies it to Gamescope's SDR look. Settings persist across Gaming Mode sessions. The panel shows whether the service is active and warns if another Gamescope color look is in use.

| Control | Range | Neutral |
| --- | --- | --- |
| Brightness | −0.25 to +0.25 | 0 |
| Contrast | 0.50 to 1.50 | 1 |
| Saturation | 0 to 2.50 | 1 |
| Gamma | 0.50 to 2 | 1 |
| Red, green and blue gain | 0.50 to 1.50 each | 1 |

The current UI is in Spanish. **Neutro** resets the controls to neutral. **Mi color actual** selects the original preset used to develop this plugin, with saturation at 2.00.

## Requirements

- Lenovo Legion Go S with SteamOS, Gamescope Gaming Mode and Decky Loader.
- The companion systemd user service, running as `deck`. It uses Python 3, `xprop` and `xwininfo`.
- The Decky backend runs with Decky's root flag to write validated settings into the player's configuration directory with the correct ownership.

The adjustment applies to SDR across Gaming Mode, including the Steam interface. HDR/PQ, hardware backlight control, and per-game profiles are outside the current scope.

## Build the Decky ZIP

From a development machine with Node.js, npm and Python 3:

```sh
npm --prefix plugin ci
npm --prefix plugin run build
bash scripts/package-plugin.sh
```

The ZIP is written to `dist/legion-color-control.zip`. Copy it to the handheld and install it from **Decky → Settings → Developer → Install Plugin from ZIP**.

## Companion service

The included SSH scripts are for updating an existing `gamescope-saturation.service` on the handheld. They back up the service and its data, preserve its enabled and running state, and print a rollback command. The SSH host key must already be trusted.

```sh
export LEGION_SSH_HOST=deck@your-device
export LEGION_SSH_KEY=/path/to/your/ssh/key
bash scripts/install-device.sh
```

For a first install, copy the repository to the handheld and run these commands there as `deck`:

```sh
install -Dm755 src/gamescope_color_control.py ~/.local/bin/gamescope-saturation
install -Dm644 src/color_settings.py ~/.local/bin/color_settings.py
install -Dm644 src/color_lut.py ~/.local/bin/color_lut.py
install -Dm644 systemd/gamescope-saturation.service ~/.config/systemd/user/gamescope-saturation.service
systemctl --user daemon-reload
systemctl --user enable gamescope-saturation.service
```

Return to Gaming Mode to start the service. If already there, start it with `systemctl --user start gamescope-saturation.service`. To turn it off, run `systemctl --user disable --now gamescope-saturation.service` and remove the panel from Decky.

For an SSH update, use the printed backup path with `bash scripts/rollback-device.sh <backup-path>` and the same SSH settings.
