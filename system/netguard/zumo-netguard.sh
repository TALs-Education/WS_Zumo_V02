#!/bin/bash
# =====================================================================
#  zumo-netguard - keep the ZumoPi V02 access network (wlan0) on defaults
#
#  wlan0 (built-in Wi-Fi)  = ACCESS network, NOT user configurable.
#      Default profiles: Controllab, Controllab_223 (WPA-PSK, DHCP).
#  wlan1 (Edimax USB)      = internet, user configurable (left alone).
#
#  On every run (at boot and every 10 min via zumo-netguard.timer):
#    1. Restores the default Controllab / Controllab_223 profiles if they
#       were deleted or changed (byte-compare with /etc/zumo-netguard/defaults).
#    2. Any other Wi-Fi profile that could take wlan0 (bound to wlan0 or
#       not bound to any device) is bound to wlan1 instead (not deleted).
#    3. Makes sure Wi-Fi radio is on and wlan0 is managed + autoconnect.
#    4. If wlan0 is not connected to a default network, brings one up.
#  Log: /var/log/zumo-netguard.log
#
#  Defaults live ONLY on the Pi (root-only, they contain the Wi-Fi key):
#     /etc/zumo-netguard/defaults/*.nmconnection
#  Capture them from the current working profiles with:
#     sudo zumo-netguard.sh --capture
# =====================================================================
set -u
DEF_DIR=/etc/zumo-netguard/defaults
NM_DIR=/etc/NetworkManager/system-connections
DEFAULTS="Controllab Controllab_223"
ACCESS_IF=wlan0
USER_IF=wlan1
LOG=/var/log/zumo-netguard.log
BOOT_WAIT=${BOOT_WAIT:-60}        # seconds to wait for wlan0 after boot

log() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }
[ "$(id -u)" -eq 0 ] || { echo "run as root (sudo)"; exit 1; }

# ---------- capture mode: save the current profiles as defaults --------
if [ "${1:-}" = "--capture" ]; then
  install -d -m 700 "$DEF_DIR"
  for n in $DEFAULTS; do
    if [ -f "$NM_DIR/$n.nmconnection" ]; then
      install -m 600 "$NM_DIR/$n.nmconnection" "$DEF_DIR/$n.nmconnection"
      log "captured default profile $n"
    else
      log "WARNING: $NM_DIR/$n.nmconnection not found - not captured"
    fi
  done
  exit 0
fi

[ -d "$DEF_DIR" ] || { log "ERROR: no defaults in $DEF_DIR (run --capture)"; exit 1; }
CHANGED=0
DEF_UUIDS=""
for n in $DEFAULTS; do
  [ -f "$DEF_DIR/$n.nmconnection" ] && DEF_UUIDS="$DEF_UUIDS $(sed -n 's/^uuid=//p' "$DEF_DIR/$n.nmconnection")"
done

# ---------- 0. netplan copies of the defaults (Trixie) ------------------
# Raspberry Pi Imager on Trixie stores Wi-Fi as /etc/netplan/90-NM-<uuid>.yaml.
# A netplan file with a default's UUID shadows our keyfile at every boot
# (it appears as "netplan-wlan0-<ssid>"): move it away.
for u in $DEF_UUIDS; do
  for y in /etc/netplan/*.yaml; do
    [ -f "$y" ] && grep -q "uuid: \"$u\"" "$y" || continue
    install -d -m 700 /root/netplan_backup
    mv "$y" /root/netplan_backup/ && log "moved netplan copy $(basename "$y") of a default profile to /root/netplan_backup"
    for r in /run/NetworkManager/system-connections/netplan-*.nmconnection; do
      [ -f "$r" ] && grep -qx "uuid=$u" "$r" && rm -f "$r"
    done
    CHANGED=1
  done
done

# ---------- 1. default profiles ---------------------------------------
for n in $DEFAULTS; do
  def="$DEF_DIR/$n.nmconnection"; cur="$NM_DIR/$n.nmconnection"
  [ -f "$def" ] || { log "WARNING: missing default $def"; continue; }
  uuid=$(sed -n 's/^uuid=//p' "$def")
  # remove other profile files that reuse the default's UUID or name (renamed copies)
  for f in "$NM_DIR"/*.nmconnection; do
    [ -f "$f" ] && [ "$f" != "$cur" ] || continue
    if grep -qx "uuid=$uuid" "$f" || grep -qx "id=$n" "$f"; then
      log "removing conflicting profile file $(basename "$f") (same uuid/name as $n)"
      rm -f "$f"; CHANGED=1
    fi
  done
  if ! cmp -s "$def" "$cur"; then
    log "restoring default profile $n ($( [ -f "$cur" ] && echo changed || echo missing ))"
    install -m 600 "$def" "$cur"; CHANGED=1
  fi
done
[ $CHANGED -eq 1 ] && nmcli connection reload

# ---------- 2. keep other Wi-Fi profiles off wlan0 --------------------
nmcli -t -f NAME,UUID,TYPE connection show | while IFS=: read -r name uuid type; do
  [ "$type" = "802-11-wireless" ] || continue
  case " $DEFAULTS " in *" $name "*) continue ;; esac
  # never re-bind a copy of a default (same UUID): that would move the default itself
  case " $DEF_UUIDS " in *" $uuid "*) continue ;; esac
  ifn=$(nmcli -g connection.interface-name connection show "$uuid" 2>/dev/null)
  if [ "$ifn" != "$USER_IF" ]; then
    log "binding user profile '$name' (was '${ifn:-any}') to $USER_IF"
    nmcli connection modify "$uuid" connection.interface-name "$USER_IF"
    # if it is currently holding wlan0, drop it
    if nmcli -t -f DEVICE,UUID connection show --active | grep -q "^$ACCESS_IF:$uuid$"; then
      nmcli connection down "$uuid" >/dev/null 2>&1
    fi
  fi
done

# ---------- 3. radio / device state -----------------------------------
[ "$(nmcli radio wifi)" = "enabled" ] || { log "Wi-Fi radio was off - turning on"; nmcli radio wifi on; }
rfkill unblock wifi 2>/dev/null
nmcli device set "$ACCESS_IF" managed yes autoconnect yes 2>/dev/null

# ---------- 4. make sure wlan0 is on a default network ----------------
on_default() {
  local c; c=$(nmcli -g GENERAL.CONNECTION device show "$ACCESS_IF" 2>/dev/null)
  local s; s=$(nmcli -g GENERAL.STATE device show "$ACCESS_IF" 2>/dev/null)
  case " $DEFAULTS " in *" $c "*) [[ "$s" == 100* ]] && return 0 ;; esac
  return 1
}
for i in $(seq 1 $((BOOT_WAIT/5))); do on_default && break; sleep 5; done
if on_default; then
  [ $CHANGED -eq 1 ] && log "OK: $ACCESS_IF on $(nmcli -g GENERAL.CONNECTION device show $ACCESS_IF)"
  exit 0
fi
log "$ACCESS_IF not on a default network ($(nmcli -g GENERAL.STATE,GENERAL.CONNECTION device show $ACCESS_IF | paste -sd' ')) - reconnecting"
nmcli device wifi rescan ifname "$ACCESS_IF" >/dev/null 2>&1; sleep 4
for n in $DEFAULTS; do
  ssid=$(sed -n 's/^ssid=//p' "$DEF_DIR/$n.nmconnection")
  if nmcli -t -f SSID device wifi list ifname "$ACCESS_IF" 2>/dev/null | grep -qx "$ssid"; then
    if nmcli connection up "$n" ifname "$ACCESS_IF" >/dev/null 2>&1; then
      log "OK: connected $ACCESS_IF to $n"; exit 0
    fi
    log "failed to connect to $n"
  fi
done
log "WARNING: no default network reachable on $ACCESS_IF (out of range?) - profiles are restored, will retry"
exit 0
