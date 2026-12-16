#!/bin/bash
# =====================================================================
#  setup_zumo.sh - configure a FRESH Raspberry Pi OS Trixie (Debian 13)
#                  Raspberry Pi 5 as a ZumoPi V02 robot computer.
#  Source: https://github.com/TALs-Education/WS_Zumo_V02  (branch: trixie)
#
#  Before running: flash Raspberry Pi OS (64-bit, Trixie) with Raspberry
#  Pi Imager and set in its OS customisation: hostname, user "pi",
#  Wi-Fi Controllab_223 (or Controllab), country IL, SSH enabled.
#
#  Run on the Pi, as user pi, in a terminal (it asks for the Wi-Fi key):
#     bash <(curl -fsSL https://raw.githubusercontent.com/TALs-Education/WS_Zumo_V02/trixie/setup_zumo.sh)
#
#  What it does (safe to run again):
#    1. apt full-upgrade + the software the lab uses (camera, OpenCV, serial,
#       I2C/GPIO, git, gh, VNC tools)
#    2. Pi settings: I2C, SPI, UART0 + UART hardware on / serial console off,
#       VNC, Wi-Fi country, user groups
#    3. Access Wi-Fi on wlan0: Controllab + Controllab_223 profiles
#       (Dual Wi-Fi guide: wlan0 = Controllab, wlan1/Edimax = internet)
#    4. Arduino: arduino-cli + RP2040 Mbed core + libraries (incl. Pololu3piPlus2040),
#       Arduino IDE 1.8.19 (skip with --no-ide)
#    5. Workspace: clones the repo to ~/WS_Zumo_V02 (git working copy for
#       development) and builds ~/WS_Zumo + zumoPy venv, aliases,
#       auto-shutdown and network guard via restore.sh
#    6. Checks: camera, battery gauge, UART link to the Zumo, Python
#       imports, an Arduino compile
#  Log: ~/zumo_setup.log
#
#  Options: --no-ide   skip the Arduino IDE (arduino-cli is always installed)
#           --no-wifi  do not touch the Wi-Fi profiles
# =====================================================================
set -uo pipefail

REPO_URL="https://github.com/TALs-Education/WS_Zumo_V02.git"
BRANCH="${ZUMO_BRANCH:-trixie}"
DEV_REPO="$HOME/WS_Zumo_V02"           # git working copy (edit + push from here)
BIN="$HOME/bin"
CLI="$BIN/arduino-cli"
FQBN="arduino:mbed_rp2040:pico"
ZUMOPI_RAW="https://raw.githubusercontent.com/TALs-Education/ZumoPi/HEAD/ZumoPi_V02/WS_Zumo/Arduino/ArduinoLibraries"
IDE_URL="https://downloads.arduino.cc/arduino-1.8.19-linuxaarch64.tar.xz"
WIFI_COUNTRY="IL"
LOG="$HOME/zumo_setup.log"

APT_PKGS="git gh rsync curl i2c-tools python3-venv python3-pip python3-dev \
python3-picamera2 python3-libcamera rpicam-apps python3-opencv opencv-data python3-numpy \
python3-serial python3-smbus python3-smbus2 python3-libgpiod gpiod python3-evdev python3-flask \
grim"

DO_IDE=1; DO_WIFI=1
for a in "$@"; do
  case "$a" in
    --no-ide) DO_IDE=0 ;;
    --no-wifi) DO_WIFI=0 ;;
    -h|--help) sed -n '2,35p' "$0"; exit 0 ;;
    *) echo "Unknown option: $a"; exit 1 ;;
  esac
done

exec > >(tee -a "$LOG") 2>&1
step() { echo; echo "================ $* ================"; }
ok()   { echo "  [OK]   $*"; }
warn() { echo "  [WARN] $*"; WARNINGS="${WARNINGS:-}\n  - $*"; }
die()  { echo "  [FAIL] $*"; exit 1; }

# ---------------------------------------------------------------- checks
step "0/6 Checks  ($(date '+%F %T'))"
[ "$(id -u)" -ne 0 ] || die "run as user pi, not root (the script uses sudo itself)"
sudo -v || die "sudo is needed"
CODENAME=$(. /etc/os-release; echo "${VERSION_CODENAME:-?}")
MODEL=$(tr -d '\0' < /proc/device-tree/model 2>/dev/null)
echo "  OS: $(. /etc/os-release; echo "$PRETTY_NAME")   board: $MODEL"
[ "$CODENAME" = "trixie" ] || warn "expected Debian 13 'trixie', found '$CODENAME' (continuing)"
[[ "$MODEL" == *"Raspberry Pi 5"* ]] || warn "expected a Raspberry Pi 5"

# Ask everything up front, so the rest can run unattended
if [ $DO_WIFI -eq 1 ]; then
  if nmcli -t -f NAME connection show | grep -qx Controllab && nmcli -t -f NAME connection show | grep -qx Controllab_223; then
    echo "  Wi-Fi profiles Controllab and Controllab_223 already exist - will only fix their settings."
    WIFI_KEY=""
  else
    [ -t 0 ] || die "run in an interactive terminal (needed to type the Wi-Fi key), or use --no-wifi"
    read -r -s -p "  Wi-Fi key for Controllab / Controllab_223 (not shown): " WIFI_KEY; echo
    [ ${#WIFI_KEY} -ge 8 ] || die "a WPA key has at least 8 characters"
  fi
fi

# ---------------------------------------------------------------- 1. apt
step "1/6 System update + lab software (apt)"
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade
MISSING=""; for p in $APT_PKGS; do apt-cache show "$p" >/dev/null 2>&1 && MISSING="$MISSING $p" || warn "apt package $p not found on $CODENAME - skipped"; done
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y $MISSING && ok "apt packages installed"

# ---------------------------------------------------------------- 2. Pi settings
step "2/6 Raspberry Pi settings"
sudo raspi-config nonint do_i2c 0        && ok "I2C on (X1200 battery gauge)"
sudo raspi-config nonint do_spi 0        && ok "SPI on"
sudo raspi-config nonint do_serial_hw 0  && ok "UART hardware on"
sudo raspi-config nonint do_serial_cons 1 && ok "serial console off (UART free for the Zumo)"
sudo raspi-config nonint do_vnc 0        && ok "VNC on (camera windows for students)"
sudo raspi-config nonint do_wifi_country "$WIFI_COUNTRY" && ok "Wi-Fi country $WIFI_COUNTRY"
CFG=/boot/firmware/config.txt
if ! grep -q '^dtparam=uart0=on' $CFG; then
  echo -e "\n[all]\ndtparam=uart0=on" | sudo tee -a $CFG >/dev/null; ok "config.txt: dtparam=uart0=on added"; REBOOT=1
else ok "config.txt: uart0 already on"; fi
sudo usermod -aG dialout,i2c,spi,gpio,video,input,render pi && ok "user pi in dialout/i2c/spi/gpio/video/input groups"

# ---------------------------------------------------------------- 3. Wi-Fi
step "3/6 Access Wi-Fi on wlan0 (Controllab / Controllab_223)"
if [ $DO_WIFI -eq 1 ]; then
  # Raspberry Pi Imager stores its Wi-Fi as profile "preconfigured": rename it if it is one of ours
  for p in $(nmcli -t -f NAME,TYPE connection show | awk -F: '$2=="802-11-wireless"{print $1}'); do
    ssid=$(nmcli -g 802-11-wireless.ssid connection show "$p")
    if [[ "$ssid" == "Controllab" || "$ssid" == "Controllab_223" ]] && [ "$p" != "$ssid" ] \
       && ! nmcli -t -f NAME connection show | grep -qx "$ssid"; then
      sudo nmcli connection modify "$p" connection.id "$ssid" && ok "renamed profile '$p' -> '$ssid' (no disconnect)"
    fi
  done
  for n in Controllab Controllab_223; do
    if ! nmcli -t -f NAME connection show | grep -qx "$n"; then
      sudo nmcli connection add type wifi con-name "$n" ifname wlan0 ssid "$n" \
        wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$WIFI_KEY" connection.autoconnect yes >/dev/null && ok "created profile $n"
    fi
  done
  # Dual Wi-Fi guide: wlan0 = Controllab (video, no default route); Edimax wlan1 = internet.
  # "modify" does not re-apply to an active connection, so this run keeps its internet link;
  # the new routing applies from the next connect / reboot.
  sudo nmcli connection modify Controllab connection.interface-name wlan0 connection.autoconnect yes \
       connection.autoconnect-priority 0 ipv4.route-metric 100 ipv4.never-default yes 802-11-wireless.mac-address ""
  sudo nmcli connection modify Controllab_223 connection.interface-name wlan0 connection.autoconnect yes \
       connection.autoconnect-priority 1 ipv4.route-metric 600 802-11-wireless.mac-address ""
  ok "Controllab: wlan0, metric 100, never-default | Controllab_223: wlan0, priority 1, metric 600"
  if nmcli -t -f NAME connection show | grep -qx "Free-TAU"; then
    sudo nmcli connection modify Free-TAU connection.interface-name wlan1 ipv4.route-metric 400 ipv4.never-default no
    ok "Free-TAU: wlan1 (Edimax), metric 400, default route"
  else
    echo "  (Free-TAU not configured - students connect the Edimax (wlan1) to the internet themselves)"
  fi
  unset WIFI_KEY
  ip -br addr show wlan0 | sed 's/^/  /'
else
  echo "  skipped (--no-wifi)"
fi

# ---------------------------------------------------------------- 4. Arduino
step "4/6 Arduino (arduino-cli, RP2040 core, libraries, IDE)"
mkdir -p "$BIN"
if [ ! -x "$CLI" ]; then
  curl -fsSL https://raw.githubusercontent.com/arduino/arduino-cli/master/install.sh | BINDIR="$BIN" sh
fi
"$CLI" version | sed 's/^/  /'
"$CLI" config init --overwrite >/dev/null 2>&1 || true
"$CLI" config set library.enable_unsafe_install true
"$CLI" core update-index
"$CLI" core install arduino:mbed_rp2040 && ok "core arduino:mbed_rp2040 installed"
for l in "ArduinoJson" "APA102" "PololuOLED" "Pushbutton" "SparkFun Qwiic OLED Arduino Library" "SparkFun VL53L5CX Arduino Library"; do
  "$CLI" lib install "$l" >/dev/null && ok "library $l" || warn "library $l failed"
done
# Pololu3piPlus2040 (works with the Zumo 2040) is not in the Library Manager: zip from the ZumoPi repo
tmpz=$(mktemp -d)
if curl -fsSL -o "$tmpz/p3pi.zip" "$ZUMOPI_RAW/pololu-3pi-plus-2040-arduino-library-main.zip" \
   && "$CLI" lib install --zip-path "$tmpz/p3pi.zip" >/dev/null; then ok "library Pololu3piPlus2040 (zip from ZumoPi repo)"
else warn "Pololu3piPlus2040 install failed"; fi
rm -rf "$tmpz"
# the Zumo's USB serial
sudo usermod -aG dialout pi
if [ $DO_IDE -eq 1 ]; then
  if [ ! -x "$HOME/Downloads/arduino-1.8.19/arduino" ]; then
    mkdir -p "$HOME/Downloads"
    curl -fL# -o /tmp/arduino-ide.tar.xz "$IDE_URL" && tar -xJf /tmp/arduino-ide.tar.xz -C "$HOME/Downloads" && rm -f /tmp/arduino-ide.tar.xz
    (cd "$HOME/Downloads/arduino-1.8.19" && ./install.sh >/dev/null 2>&1) && ok "Arduino IDE 1.8.19 installed (desktop + menu icon)"
  else ok "Arduino IDE 1.8.19 already installed"; fi
fi

# ---------------------------------------------------------------- 5. workspace
step "5/6 Workspace from GitHub ($BRANCH)"
if [ -d "$DEV_REPO/.git" ]; then
  git -C "$DEV_REPO" fetch origin && git -C "$DEV_REPO" checkout "$BRANCH" && git -C "$DEV_REPO" pull --ff-only \
    && ok "updated $DEV_REPO" || warn "could not fast-forward $DEV_REPO (local changes?) - using it as is"
else
  git clone -b "$BRANCH" "$REPO_URL" "$DEV_REPO" && ok "cloned to $DEV_REPO (edit and push from here)"
fi
git -C "$DEV_REPO" log -1 --format='  version: %h %cd %s' --date=short
# Build ~/WS_Zumo, venv, aliases, auto-shutdown, network guard (no prompt: fresh Pi)
ZUMO_REPO="${ZUMO_REPO:-$REPO_URL}" ZUMO_BRANCH="$BRANCH" bash "$DEV_REPO/restore.sh" -y \
  || warn "restore.sh reported problems (see above)"

# ---------------------------------------------------------------- 6. checks
step "6/6 Checks"
rpicam-hello --list-cameras 2>/dev/null | grep -E '^\s*[0-9] :' | sed 's/^/  camera: /' || true
rpicam-hello --list-cameras 2>/dev/null | grep -qE '^\s*0 :' && ok "camera found" || warn "no camera found"
if sudo i2cdetect -y 1 2>/dev/null | grep -q ' 36'; then ok "X1200 battery gauge at I2C 0x36"; else warn "battery gauge (I2C 0x36) not found"; fi
for t in /dev/ttyAMA10 /dev/ttyAMA0; do [ -e $t ] && ok "UART $t present"; done
UL=$("$HOME/WS_Zumo/zumoPy/bin/python" - <<'EOF' 2>/dev/null
import serial,time
try:
    s=serial.Serial('/dev/ttyAMA10',115200,timeout=0.3); t=time.time(); n=0
    while time.time()-t<2:
        if s.readline(): n+=1
    print(n)
except Exception as e: print(0)
EOF
)
[ "${UL:-0}" -gt 0 ] && ok "UART link: $UL messages from the Zumo in 2 s" \
  || echo "  [info] no messages from the Zumo on /dev/ttyAMA10 (normal unless Teleoperate/PathControl firmware is running)"
ls /dev/ttyACM* >/dev/null 2>&1 && ok "Zumo USB serial: $(ls /dev/ttyACM* | paste -sd' ')" || echo "  [info] Zumo not on USB (/dev/ttyACM*)"
if "$CLI" compile --fqbn "$FQBN" "$HOME/WS_Zumo/Arduino/Examples/BlinkLEDs" >/dev/null 2>&1; then ok "Arduino compile (BlinkLEDs)"; else warn "Arduino compile of BlinkLEDs failed"; fi
"$HOME/WS_Zumo/zumoPy/bin/python" - <<'EOF'
import importlib
for m in ["numpy","cv2","picamera2","serial","smbus","gpiod","evdev","flask","dash","dash_daq","plotly","matplotlib"]:
    try:
        x = importlib.import_module(m); print(f"  [OK]   import {m:11s} {getattr(x,'__version__','')}")
    except Exception as e:
        print(f"  [WARN] import {m:11s} FAILED: {e}")
EOF

step "Done  ($(date '+%F %T'))"
[ -n "${WARNINGS:-}" ] && echo -e "  Warnings:${WARNINGS}" || echo "  No warnings."
cat <<EOF

  Next steps:
   - Reboot once (interfaces / groups):  sudo reboot
   - Edit examples in $DEV_REPO, then copy to the workspace with:
        zumoRestore   (resets ~/WS_Zumo from GitHub)  - or work in ~/WS_Zumo directly
   - To push changes from the Pi: gh auth login   (then git push in $DEV_REPO)
   - Log of this run: $LOG
EOF
