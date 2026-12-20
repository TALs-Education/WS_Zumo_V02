#!/bin/bash
# =====================================================================
#  prepare_image.sh - clean the reference ZumoPi V02 before making an SD image
#
#  Run ON THE PI that will be imaged, as user pi:
#     bash ~/WS_Zumo_V02/imaging/prepare_image.sh        (asks for confirmation)
#
#  1. Updates the git working copy ~/WS_Zumo_V02 (fast-forward only)
#  2. Resets ~/WS_Zumo, aliases, auto-shutdown and network guard to the
#     GitHub default with restore.sh (keeps the zumoPy venv, installs the
#     tested package versions) - ALL USER DATA IN ~/WS_Zumo IS ERASED
#  3. Removes test files, logs, caches, shell history and package archives
#
#  It does NOT change this Pi's identity (SSH keys, machine-id): that is done
#  inside the image file by make_image.sh, so this robot keeps working as is.
#  Next step: sudo bash ~/WS_Zumo_V02/imaging/make_image.sh /media/pi/<stick>/zumopi.img
# =====================================================================
set -uo pipefail
DEV_REPO="$HOME/WS_Zumo_V02"
ok()   { echo "  [OK]   $*"; }
warn() { echo "  [WARN] $*"; }

[ "$(id -u)" -ne 0 ] || { echo "run as user pi (not sudo)"; exit 1; }
sudo -n true 2>/dev/null || sudo -v || exit 1

if [ "${1:-}" != "-y" ]; then
  echo "This prepares THIS Pi for imaging:"
  echo "  - ~/WS_Zumo is reset to the GitHub default: user files there are ERASED"
  echo "  - test files, logs, caches and shell history are deleted"
  read -r -p "Type PREPARE to continue: " a
  [ "$a" = "PREPARE" ] || { echo "Aborted - nothing changed."; exit 1; }
fi

echo "== 1. git working copy $DEV_REPO"
if [ -d "$DEV_REPO/.git" ]; then
  if [ -n "$(git -C "$DEV_REPO" status --porcelain)" ]; then
    warn "$DEV_REPO has local changes - left as is (commit/push or discard them, then run again)"
    git -C "$DEV_REPO" status --short | head -10 | sed 's/^/         /'
    exit 1
  fi
  git -C "$DEV_REPO" fetch -q origin && git -C "$DEV_REPO" checkout -q main && git -C "$DEV_REPO" pull -q --ff-only \
    && ok "updated to $(git -C "$DEV_REPO" log -1 --format='%h %s')" || { warn "could not update $DEV_REPO"; exit 1; }
else
  warn "$DEV_REPO not found (run setup_zumo.sh first)"; exit 1
fi

echo "== 2. workspace, aliases, services from GitHub (restore.sh)"
bash "$DEV_REPO/restore.sh" -y --keep-venv || { warn "restore.sh failed - fix before imaging"; exit 1; }
rm -rf "$HOME/WS_Zumo_backups"            # the archive restore.sh just made of the old workspace
ok "workspace reset to the GitHub default"

echo "== 3. clean-up"
rm -rf "$HOME"/tests "$HOME"/extest_* "$HOME"/run_examples.sh "$HOME"/motor_*.py \
       "$HOME"/setup_zumo.sh "$HOME"/zumo_setup.log "$HOME"/.zumo_restore \
       "$HOME"/.cache "$HOME"/.bash_history "$HOME"/.python_history "$HOME"/.lesshst \
       "$HOME"/.wget-hsts "$HOME"/.local/share/Trash "$HOME"/.local/share/recently-used.xbel \
       "$HOME"/Downloads/*.tar.xz 2>/dev/null
sudo rm -rf /root/netplan_backup /root/netrepair.log /root/.bash_history
sudo apt-get -qq autoremove -y >/dev/null 2>&1; sudo apt-get -qq clean
sudo journalctl -q --vacuum-time=1s >/dev/null 2>&1
sudo find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -delete
sudo find /var/log -type f -exec truncate -s 0 {} +
ok "test files, logs, caches, history, package archives removed"
history -c 2>/dev/null || true

echo
df -h / | sed 's/^/  /'
echo
echo "  Ready. Plug in the USB stick, then make the image:"
echo "     sudo bash $DEV_REPO/imaging/make_image.sh /media/pi/<stick>/zumopi_$(date +%Y%m%d).img"
