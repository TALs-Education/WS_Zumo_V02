# WS_Zumo_V02
ZumoPi V02 Workspace

The default workspace (`/home/pi/WS_Zumo`) and Python environment of the ZumoPi V02 robot
(Raspberry Pi 5, Raspberry Pi OS / Debian 12 bookworm, Python 3.11).
Snapshot taken 2026-12-16 from a working robot.

## Reset a Pi to the default environment

> **Warning:** a restore **erases all user data in `~/WS_Zumo`**. Your own files are deleted,
> changed examples are overwritten and the `zumoPy` venv is rebuilt. The script asks you to type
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
3. Archives the current `~/WS_Zumo` to `~/WS_Zumo_backups/WS_Zumo_<date>.tgz`.
4. Makes `~/WS_Zumo` identical to `WS_Zumo/` in the repo: extra files are deleted and changed files are overwritten.
5. Installs any missing system Python packages: picamera2, opencv, numpy, flask, serial, smbus, gpiod.
6. Rebuilds the `~/WS_Zumo/zumoPy` venv (`--system-site-packages`) and installs `python_env/requirements_venv.txt`.
7. Checks that every module the examples import can be loaded, and adds the `zumoRestore` alias to `~/.bashrc`.

| Option | Effect |
|---|---|
| `--keep-venv` | Keeps the existing venv and only re-installs the requirements |
| `--no-apt` | Skips the apt step |
| `-y` | Skips the confirmation (for scripted use) |

To get files back from a restore, unpack the safety archive: `tar xzf ~/WS_Zumo_backups/WS_Zumo_<date>.tgz -C /tmp`.

## Contents

| Path | |
|---|---|
| `WS_Zumo/` | Arduino examples, Python examples and demonstrations, Student folder, .vscode |
| `python_env/requirements_venv.txt` | Packages installed inside the zumoPy venv (`pip freeze --local`) |
| `python_env/requirements_full.txt` | Every package the venv sees, including system site-packages |
| `python_env/apt_python3_packages.txt` | Versions of the apt `python3-*` packages |
| `python_env/apt_manual_packages.txt`, `apt_all_packages.txt` | Full list of apt packages |
| `restore.sh` | The restore script |
| `backup/` | *Local only, not on GitHub*: exact tar copies of the workspace and venv |

Activate the environment:

```bash
source ~/WS_Zumo/zumoPy/bin/activate
```
