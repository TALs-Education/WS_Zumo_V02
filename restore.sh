#!/bin/bash
# =====================================================================
#  zumoRestore - restore the ZumoPi V02 workspace and Python environment
#  Source: https://github.com/TALs-Education/WS_Zumo_V02
#
#  Run on the Raspberry Pi (as user pi):
#     zumoRestore                 (alias, installed by this script)
#  or the first time:
#     bash <(curl -fsSL https://raw.githubusercontent.com/TALs-Education/WS_Zumo_V02/main/restore.sh)
#  (main = Raspberry Pi OS Trixie / Debian 13; the Bookworm state is tag bookworm-2026)
#
#  RESETS THE ENVIRONMENT TO DEFAULT: everything in ~/WS_Zumo that is not
#  in the repo is ERASED, changed files are overwritten, and the zumoPy venv
#  is rebuilt, ~/.bashrc and ~/.bash_aliases (zumo* commands) are replaced
#  and the 3-hour auto-shutdown timer is re-installed and enabled.
#  The user must confirm by typing RESTORE.
#  (A safety archive of the old workspace is saved in ~/WS_Zumo_backups.)
#
#  Options:
#     --keep-venv     do not rebuild the zumoPy venv (only re-install requirements)
#     --no-apt        skip installing missing system (apt) Python packages
#     -y, --yes       skip the confirmation (for scripted use)
# =====================================================================
set -euo pipefail

REPO_URL="${ZUMO_REPO:-https://github.com/TALs-Education/WS_Zumo_V02.git}"   # ZUMO_REPO: test override (path/bundle)
BRANCH="${ZUMO_BRANCH:-main}"
SRC="$HOME/.zumo_restore/WS_Zumo_V02"      # local clone of the repo
WS="$HOME/WS_Zumo"                         # the workspace students use
VENV="$WS/zumoPy"                          # Python venv (uses system site-packages)
BACKUPS="$HOME/WS_Zumo_backups"
EMPTY_DIRS="Student Captures"              # default empty folders inside WS_Zumo (Captures: CameraStream.py)
ALIAS_LINE="alias zumoRestore='bash <(curl -fsSL https://raw.githubusercontent.com/TALs-Education/WS_Zumo_V02/main/restore.sh)'"
CODENAME=$(. /etc/os-release; echo "${VERSION_CODENAME:-unknown}")

# apt packages that provide the modules used by the examples
APT_PKGS="python3-venv python3-pip python3-picamera2 python3-libcamera python3-opencv python3-numpy \
python3-flask python3-serial python3-smbus python3-smbus2 python3-libgpiod python3-evdev i2c-tools rsync git"

REBUILD=1; DO_APT=1; YES=0
for a in "$@"; do
  case "$a" in
    --keep-venv) REBUILD=0 ;;
    --no-apt) DO_APT=0 ;;
    -y|--yes) YES=1 ;;
    -h|--help) sed -n '2,22p' "$0" 2>/dev/null || true; exit 0 ;;
    *) echo "Unknown option: $a"; exit 1 ;;
  esac
done

step() { echo; echo "==== $*"; }

cat <<EOF

 ***************************************************************
 *  zumoRestore - RESET ZumoPi V02 ENVIRONMENT TO DEFAULT       *
 ***************************************************************
  Source : $REPO_URL ($BRANCH)
  Target : $WS

  WARNING: this ERASES ALL USER DATA stored in the environment:
    - every file/folder in $WS that is not part of the default
      workspace (your own code, logs, recordings) is DELETED
    - default files you changed are OVERWRITTEN
    - the Python venv $VENV is deleted and rebuilt$( [ $REBUILD -eq 0 ] && echo " (skipped: --keep-venv)")
    - ~/.bashrc and ~/.bash_aliases are replaced by the defaults
      (your own aliases/settings there are removed)
    - the auto-shutdown timer (3 h after boot) is re-installed and
      enabled from the next boot
    - the network guard (wlan0 = Controllab / Controllab_223) is
      re-installed; wlan1 (Edimax) user settings are kept
  A safety archive of the current workspace and shell files is saved in
    $BACKUPS

EOF
if [ $YES -eq 0 ]; then
  if [ ! -t 0 ]; then
    echo "No terminal to confirm on. Re-run interactively, or with -y to skip the prompt."; exit 1
  fi
  read -r -p "Type RESTORE (capitals) to erase user data and restore defaults: " ans
  [ "$ans" = "RESTORE" ] || { echo "Aborted - nothing was changed."; exit 1; }
fi

# ---- 0. tools -------------------------------------------------------
if ! command -v git >/dev/null || ! command -v rsync >/dev/null; then
  step "Installing git/rsync"
  sudo apt-get update && sudo apt-get install -y git rsync
fi

# ---- 1. get the repo -----------------------------------------------
step "1/6 Fetching repository"
if [ -d "$SRC/.git" ] && [ "$(git -C "$SRC" remote get-url origin 2>/dev/null)" != "$REPO_URL" ]; then
  rm -rf "$SRC"      # source changed (e.g. test bundle -> GitHub): start clean
fi
if [ -d "$SRC/.git" ]; then
  git -C "$SRC" fetch --depth 1 origin "$BRANCH"
  git -C "$SRC" reset --hard "origin/$BRANCH"
  git -C "$SRC" clean -fdq
else
  mkdir -p "$(dirname "$SRC")"
  for i in 1 2 3; do
    rm -rf "$SRC"; git clone --depth 1 -b "$BRANCH" "$REPO_URL" "$SRC" && break
    echo "  clone failed (try $i/3)"; sleep $((i*15))
  done
  [ -d "$SRC/.git" ] || { echo "  ERROR: could not download $REPO_URL - nothing was changed"; exit 1; }
fi
git -C "$SRC" log -1 --format='  repo version: %h  %cd  %s' --date=short

# ---- 2. archive the current workspace ------------------------------
step "2/6 Archiving current workspace"
ITEMS=""
for f in WS_Zumo .bashrc .bash_aliases; do [ -e "$HOME/$f" ] && ITEMS="$ITEMS $f"; done
if [ -n "$ITEMS" ]; then
  mkdir -p "$BACKUPS"
  ARCH="$BACKUPS/WS_Zumo_$(date +%Y%m%d_%H%M%S).tgz"
  tar czf "$ARCH" -C "$HOME" --exclude="WS_Zumo/zumoPy" $ITEMS
  echo "  saved $ARCH ($ITEMS )"
else
  echo "  nothing to archive"
fi

# ---- 3. restore workspace files ------------------------------------
step "3/6 Restoring workspace files"
mkdir -p "$WS"
rsync -a --delete --exclude=/zumoPy/ "$SRC/WS_Zumo/" "$WS/"
# empty default folders (git does not store empty folders)
for d in $EMPTY_DIRS; do mkdir -p "$WS/$d"; done
echo "  $WS reset to default"

# ---- 3b. shell aliases and auto-shutdown ---------------------------
step "3b/6 Shell aliases (~/.bashrc, ~/.bash_aliases) and auto-shutdown"
# ~/.bashrc = this OS's default (/etc/skel) + the ZumoPi block
{ cat /etc/skel/.bashrc; cat "$SRC/system/bashrc_zumo"; } > "$HOME/.bashrc"
install -m 644 "$SRC/system/bash_aliases" "$HOME/.bash_aliases"
echo "  ~/.bashrc and ~/.bash_aliases restored (zumoPower, zumoJoystick, zumoShutdown,"
echo "  autoShutdownOff, autoShutdownState, zumoCompile, zumoUpload, zumoRestore)"
sudo install -m 644 "$SRC/system/autoshutdown.service" /etc/systemd/system/autoshutdown.service
sudo install -m 644 "$SRC/system/autoshutdown.timer"   /etc/systemd/system/autoshutdown.timer
sudo systemctl daemon-reload
# enable only (no --now): OnBootSec counts from boot, so starting it now on a Pi
# that has been up > 3 h would power it off immediately.
sudo systemctl enable autoshutdown.timer >/dev/null 2>&1
echo "  autoshutdown.timer installed + enabled (active from next boot;"
echo "  this boot: $(systemctl is-active autoshutdown.timer))"

# network guard: keeps wlan0 on Controllab / Controllab_223 (access network)
sudo install -m 755 "$SRC/system/netguard/zumo-netguard.sh"      /usr/local/sbin/zumo-netguard.sh
sudo install -m 644 "$SRC/system/netguard/zumo-netguard.service" /etc/systemd/system/zumo-netguard.service
sudo install -m 644 "$SRC/system/netguard/zumo-netguard.timer"   /etc/systemd/system/zumo-netguard.timer
# the default profiles contain the Wi-Fi key, so they are NOT in the (public) repo:
# keep the ones on the Pi, or capture them from the current working profiles
if ! sudo test -f /etc/zumo-netguard/defaults/Controllab.nmconnection; then
  sudo /usr/local/sbin/zumo-netguard.sh --capture
fi
sudo systemctl daemon-reload
sudo systemctl enable --now zumo-netguard.timer >/dev/null 2>&1
if sudo test -f /etc/zumo-netguard/defaults/Controllab.nmconnection; then
  echo "  zumo-netguard installed (wlan0 defaults enforced at boot + every 10 min)"
else
  echo "  WARNING: zumo-netguard installed but no default Controllab profiles found on this Pi."
  echo "           Connect wlan0 to Controllab / Controllab_223, then: sudo zumo-netguard.sh --capture"
fi

# ---- 4. system (apt) Python packages -------------------------------
step "4/6 System Python packages"
if [ $DO_APT -eq 1 ]; then
  MISSING=""
  for p in $APT_PKGS; do
    dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed" || MISSING="$MISSING $p"
  done
  if [ -n "$MISSING" ]; then
    echo "  installing:$MISSING"
    sudo dpkg --configure -a
    for i in 1 2 3; do
      sudo apt-get -o Acquire::Retries=5 -o DPkg::Lock::Timeout=600 update \
        && sudo apt-get -y -o Acquire::Retries=5 -o DPkg::Lock::Timeout=600 install $MISSING && break
      echo "  apt failed (try $i/3)"; sleep $((i*15))
    done
  else
    echo "  all required apt packages present"
  fi
  echo "  (full reference list: python_env/apt_python3_packages.txt)"
else
  echo "  skipped (--no-apt)"
fi

# ---- 5. virtual environment ----------------------------------------
step "5/6 Python virtual environment ($VENV)"
if [ $REBUILD -eq 1 ] || ! "$VENV/bin/python" -c "import sys" >/dev/null 2>&1; then
  rm -rf "$VENV"
  python3 -m venv --system-site-packages "$VENV"
  echo "  created new venv"
fi
"$VENV/bin/python" -m pip install --upgrade pip >/dev/null 2>&1 || true
# requirements for this OS: tested lock file first, then the unpinned list, then the Bookworm one
REQ=""
for f in "requirements_${CODENAME}.lock" "requirements_${CODENAME}.txt" "requirements_venv.txt"; do
  [ -f "$SRC/python_env/$f" ] && { REQ="$SRC/python_env/$f"; break; }
done
# never let pip replace the system numpy: apt OpenCV and picamera2 are built against it
SYS_NUMPY=$(/usr/bin/python3 -c 'import numpy; print(numpy.__version__)' 2>/dev/null || true)
CONSTRAINTS=$(mktemp); [ -n "$SYS_NUMPY" ] && echo "numpy==$SYS_NUMPY" > "$CONSTRAINTS"
echo "  requirements: $(basename "$REQ")   numpy pinned to system $SYS_NUMPY"
# retried: a Wi-Fi drop mid-download should not leave a half-built venv
for i in 1 2 3; do
  "$VENV/bin/python" -m pip install --retries 10 --timeout 60 -r "$REQ" -c "$CONSTRAINTS" && break
  echo "  pip failed (try $i/3)"; sleep $((i*15))
done
rm -f "$CONSTRAINTS"

# ---- 6. verify + alias ---------------------------------------------
step "6/6 Verifying"
FAIL=0
for m in numpy cv2 picamera2 serial smbus gpiod flask dash dash_daq plotly matplotlib evdev; do
  if "$VENV/bin/python" -c "import $m" >/dev/null 2>&1; then
    printf "  %-12s OK\n" "$m"
  else
    printf "  %-12s MISSING\n" "$m"; FAIL=1
  fi
done

if ! grep -qF "alias zumoRestore=" "$HOME/.bashrc" "$HOME/.bash_aliases" 2>/dev/null; then   # (normally in bashrc_zumo)
  { echo ""; echo "# ZumoPi V02: reset workspace + Python env to default from GitHub"; echo "$ALIAS_LINE"; } >> "$HOME/.bashrc"
  echo "  added zumoRestore alias to ~/.bashrc"
fi

echo
if [ $FAIL -eq 0 ]; then
  echo "zumoRestore: DONE. Open a new terminal (or run: source ~/.bashrc) to load the"
  echo "aliases and the zumoPy venv."
else
  echo "zumoRestore: finished with MISSING modules (see above)."; exit 2
fi
