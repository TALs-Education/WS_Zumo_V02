# WS_Zumo_V02
ZumoPi V02 Workspace

The default workspace (`/home/pi/WS_Zumo`) and Python environment of the ZumoPi V02 robot
(Raspberry Pi 5, Raspberry Pi OS / Debian 12 bookworm, Python 3.11).
Snapshot taken 2026-12-16 from a working robot.

## Branches

| Branch | OS | Use |
|---|---|---|
| `main` | Raspberry Pi OS Bookworm (Debian 12, Python 3.11) | Robots in use this semester |
| `trixie` | Raspberry Pi OS Trixie (Debian 13, Python 3.13) | Next semester's image, in development |

## Set up a new Pi (Trixie)

1. Flash **Raspberry Pi OS (64-bit)** (Trixie) with Raspberry Pi Imager. In its OS customisation, set:
   - the hostname and user `pi`
   - Wi-Fi `Controllab_223` (or `Controllab`) and country `IL`
   - SSH enabled
2. Boot the Pi, open a terminal on it (or SSH in), and run:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/TALs-Education/WS_Zumo_V02/trixie/setup_zumo.sh)
```

The script asks once for the Controllab Wi-Fi key, then runs unattended and logs to `~/zumo_setup.log`. It:
- runs a system upgrade and installs the lab software: camera, OpenCV, serial, I2C/GPIO, git, gh
- sets up the Pi: I2C, SPI, UART0 on, serial console off, VNC on, Wi-Fi country
- creates the access Wi-Fi profiles on wlan0, following the Dual Wi-Fi guide
- installs arduino-cli, the RP2040 board package, the libraries (including Pololu3piPlus2040) and Arduino IDE 1.8.19 (`--no-ide` skips the IDE)
- clones this repo to `~/WS_Zumo_V02`, a git working copy for editing and pushing
- builds `~/WS_Zumo` with the zumoPy venv, aliases, auto-shutdown and network guard by running `restore.sh`
- checks the camera, battery gauge, UART link, Python imports and an Arduino compile

Reboot once when it finishes. To push changes from the Pi, run `gh auth login` first.

## Reset a Pi to the default environment

> **Warning:** a restore **erases all user data in `~/WS_Zumo`**. Your own files are deleted,
> changed examples are overwritten, the `zumoPy` venv is rebuilt, and `~/.bashrc` and `~/.bash_aliases`
> are replaced with the defaults. The script asks you to type
> `RESTORE` before it changes anything, and it saves a safety archive in `~/WS_Zumo_backups/` first.

On the Pi, run:

```bash
zumoRestore
```

On a Pi that does not have the alias yet, run this once (it also installs the alias):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/TALs-Education/WS_Zumo_V02/main/restore.sh)
```

What it does:

1. Shows the warning and waits for you to type `RESTORE`. Anything else aborts with no changes.
2. Clones or updates this repo into `~/.zumo_restore/WS_Zumo_V02`.
3. Archives the current `~/WS_Zumo`, `~/.bashrc` and `~/.bash_aliases` to `~/WS_Zumo_backups/WS_Zumo_<date>.tgz`.
4. Makes `~/WS_Zumo` identical to `WS_Zumo/` in the repo: extra files are deleted and changed files are overwritten.
   It also restores the shell files from `system/` and the auto-shutdown timer:
   - `~/.bashrc` activates the zumoPy venv by default, adds `~/bin` (arduino-cli) to PATH, and defines `zumoRestore`.
   - `~/.bash_aliases` defines `zumoPower`, `zumoJoystick`, `zumoShutdown`, `autoShutdownOff`, `autoShutdownState`, `zumoCompile` and `zumoUpload`.
   - `autoshutdown.timer` and `autoshutdown.service` (power off 3 h after boot) are installed and enabled. The timer starts counting from the **next** boot, so a restore never shuts the Pi down immediately. Use `autoShutdownOff` to skip it for one session.
5. Installs any missing system Python packages: picamera2, opencv, numpy, flask, serial, smbus, gpiod.
6. Rebuilds the `~/WS_Zumo/zumoPy` venv (`--system-site-packages`) and installs `python_env/requirements_venv.txt`.
7. Checks that every module the examples import can be loaded, and adds the `zumoRestore` alias to `~/.bashrc`.

| Option | Effect |
|---|---|
| `--keep-venv` | Keeps the existing venv and only re-installs the requirements |
| `--no-apt` | Skips the apt step |
| `-y` | Skips the confirmation (for scripted use) |

To get files back from a restore, unpack the safety archive: `tar xzf ~/WS_Zumo_backups/WS_Zumo_<date>.tgz -C /tmp`.

## Network guard (zumo-netguard)

The robots are reached **only** through the built-in Wi-Fi (**wlan0**), which has two default
profiles: `Controllab` and `Controllab_223`. The Edimax USB adapter (**wlan1**) is the internet
link, and users may configure it freely.

`zumo-netguard` runs 20 s after boot and then every 10 min. Each run:

1. Restores `Controllab` and `Controllab_223` if they were deleted or changed in any way, and removes renamed copies of them.
2. Moves any other Wi-Fi profile that could take wlan0 onto wlan1. These profiles are moved, not deleted.
3. Turns the Wi-Fi radio on and sets wlan0 to managed and autoconnect.
4. If wlan0 isn't on a default network, rescans and connects to whichever default network is in range.

| | |
|---|---|
| Log | `/var/log/zumo-netguard.log` |
| Run now | `sudo zumo-netguard.sh` |
| Default profiles | `/etc/zumo-netguard/defaults/`, root-only, **on the Pi only** |

The default profiles contain the Wi-Fi key, so they are not stored in this public repo.
`zumoRestore` keeps the ones already on the Pi. On a new Pi it captures them from the current
wlan0 profiles, so connect wlan0 to both networks first, or run `sudo zumo-netguard.sh --capture`
afterwards.

## Contents

| Path | |
|---|---|
| `WS_Zumo/` | Arduino examples, Python examples and demonstrations, .vscode. The empty `Student/` folder is created by `restore.sh`, because git does not store empty folders |
| `python_env/requirements_venv.txt` | Packages installed inside the zumoPy venv (`pip freeze --local`) |
| `python_env/requirements_full.txt` | Every package the venv sees, including system site-packages |
| `python_env/apt_python3_packages.txt` | Versions of the apt `python3-*` packages |
| `python_env/apt_manual_packages.txt`, `apt_all_packages.txt` | Full list of apt packages |
| `system/bashrc`, `system/bash_aliases` | Default shell files with the zumo commands |
| `system/autoshutdown.timer`, `.service` | Auto power-off 3 h after boot |
| `system/netguard/` | `zumo-netguard` script, service and timer (see below) |
| `python_env/arduino_cli_env.txt` | arduino-cli cores and libraries (reference only, not restored) |
| `restore.sh` | The restore script |
| `backup/` | *Local only, not on GitHub*: exact tar copies of the workspace and venv |

Activate the environment:

```bash
source ~/WS_Zumo/zumoPy/bin/activate
```
