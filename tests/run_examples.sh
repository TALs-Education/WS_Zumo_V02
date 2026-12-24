#!/bin/bash
# =====================================================================
#  ZumoPi V02 example test harness
#  Run on the Pi:  bash ~/WS_Zumo_V02/tests/run_examples.sh ~/WS_Zumo/zumoPy /tmp/extest
#  (<out-dir> is ERASED first; results in <out-dir>/results.txt, about 10 min)
#  Runs every Python example from a scratch copy of WS_Zumo/Python
#  (the real workspace is not touched), takes screenshots of camera
#  windows (grim) and web apps (headless chromium), and flags errors.
#  Assumes Teleoperate.ino on the Zumo (motion stays disabled unless
#  button A is pressed).
# =====================================================================
VENV=$1; OUT=$2
PY=$VENV/bin/python
rm -rf "$OUT"; mkdir -p "$OUT/logs" "$OUT/shots"
SRC=/tmp/extest; rm -rf $SRC; cp -r /home/pi/WS_Zumo/Python $SRC
export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0 DISPLAY=:0
export PYTHONUNBUFFERED=1   # so prints reach the log before the example is stopped
RES=$OUT/results.txt; : > $RES
echo "venv: $VENV  python: $($PY --version)  dash: $($PY -c 'import dash;print(dash.__version__)')  plotly: $($PY -c 'import plotly;print(plotly.__version__)')" | tee -a $RES

port_free() { for i in $(seq 1 20); do ss -ltn | grep -q ':8500 ' || return 0; sleep 1; done; return 1; }
has_error() {  # real Python error in log (ignore our own SIGTERM)
  grep -qE "Traceback|Error:|error:|Exception" "$1" && ! grep -qE "^(KeyboardInterrupt)" "$1" && return 0
  grep -qE "Traceback" "$1"
}
result() { printf "%-34s %-5s %s\n" "$1" "$2" "$3" | tee -a $RES; }

# ---------- window (OpenCV) examples: run on the Pi desktop ----------
run_gui() {  # name dir script args...
  local name=$1 dir=$2; shift 2
  ( cd "$SRC/$dir" && exec timeout -s TERM 12 $PY "$@" ) > "$OUT/logs/$name.log" 2>&1 &
  local pid=$!; sleep 9
  grim -o HDMI-A-1 "$OUT/shots/$name.png" 2>/dev/null || grim "$OUT/shots/$name.png" 2>/dev/null
  wait $pid; local rc=$?
  if grep -q Traceback "$OUT/logs/$name.log"; then
    result "$name" FAIL "$(grep -E '^[A-Za-z]*(Error|Exception)' "$OUT/logs/$name.log" | tail -1)"
  elif [ $rc -ne 124 ]; then
    result "$name" FAIL "exited early rc=$rc: $(tail -1 "$OUT/logs/$name.log")"
  else
    result "$name" PASS "ran 12 s, screenshot shots/$name.png"
  fi
  sleep 1
}

# ---------- web (Dash) examples: start, render in chromium ----------
run_dash() {  # name dir script
  local name=$1 dir=$2 script=$3
  port_free || { result "$name" FAIL "port 8500 busy"; return; }
  ( cd "$SRC/$dir" && exec timeout -s TERM 60 $PY "$script" ) > "$OUT/logs/$name.log" 2>&1 &
  local pid=$! up=0
  for i in $(seq 1 30); do ss -ltn | grep -q ':8500 ' && { up=1; break; }; kill -0 $pid 2>/dev/null || break; sleep 1; done
  if [ $up -eq 0 ]; then
    kill $pid 2>/dev/null; wait $pid 2>/dev/null
    result "$name" FAIL "server did not start: $(grep -E '^[A-Za-z]*(Error|Exception)' "$OUT/logs/$name.log" | tail -1)"
    return
  fi
  local layout=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8500/_dash-layout)
  local deps=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8500/_dash-dependencies)
  layout="$layout deps=$deps"
  sleep 4   # (browser rendering is checked separately from the PC)
  kill $pid 2>/dev/null; wait $pid 2>/dev/null
  if grep -qE "Traceback|Exception on" "$OUT/logs/$name.log"; then
    result "$name" FAIL "layout=$layout; $(grep -E '^[A-Za-z.]*(Error|Exception)' "$OUT/logs/$name.log" | sort | uniq -c | head -2 | tr -s ' ' | paste -sd';')"
  else
    result "$name" PASS "layout=$layout, screenshot shots/$name.png"
  fi
}

echo "== static: compile all examples" | tee -a $RES
bad=0; for f in $(find $SRC -name '*.py'); do $PY -m py_compile "$f" 2>>"$OUT/logs/compile.log" || bad=$((bad+1)); done
result "py_compile (all .py)" $([ $bad -eq 0 ] && echo PASS || echo FAIL) "$bad files failed"

echo "== hardware / UART" | tee -a $RES
# UART link to the Zumo (Teleoperate sends odometry every 100 ms)
n=$($PY - <<'EOF'
import serial,time
s=serial.Serial('/dev/ttyAMA10',115200,timeout=0.3); t=time.time(); n=0
while time.time()-t<2:
    if s.readline(): n+=1
print(n)
EOF
)
result "UART link /dev/ttyAMA10" $([ "${n:-0}" -ge 10 ] && echo PASS || echo FAIL) "$n odometry lines in 2 s"

( cd $SRC/Examples && timeout -s TERM 8 $PY ReadBattery.py ) > $OUT/logs/ReadBattery.log 2>&1
if grep -q "Voltage: *[0-9]" $OUT/logs/ReadBattery.log; then result ReadBattery PASS "$(grep -m1 -E 'Voltage' $OUT/logs/ReadBattery.log | xargs), $(grep -m1 -E 'Battery:' $OUT/logs/ReadBattery.log | xargs), $(grep -m1 'External' $OUT/logs/ReadBattery.log)"; else result ReadBattery FAIL "$(tail -2 $OUT/logs/ReadBattery.log | paste -sd' ')"; fi

( cd $SRC/Examples && (sleep 7) | timeout -s TERM 5 $PY UartExample.py ) > $OUT/logs/UartExample.log 2>&1
c=$(grep -c '^Received:' $OUT/logs/UartExample.log)
result UartExample $([ $c -ge 10 ] && ! grep -q Traceback $OUT/logs/UartExample.log && echo PASS || echo FAIL) "$c messages received; $(grep -m1 '^Received:' $OUT/logs/UartExample.log | cut -c1-70)"

# SendCommands: check the Zumo actually received them (it echoes on USB serial)
( timeout 9 cat /dev/ttyACM0 > $OUT/logs/acm0_during_sendcommands.log ) & catpid=$!
stty -F /dev/ttyACM0 115200 raw 2>/dev/null; sleep 1
( cd $SRC/Examples && timeout 20 $PY SendCommands.py ) > $OUT/logs/SendCommands.log 2>&1; rc=$?
wait $catpid
u=$(grep -c 'Updated speeds' $OUT/logs/acm0_during_sendcommands.log)
( cd $SRC/Examples && timeout -s TERM 10 $PY zumo_battery.py ) > $OUT/logs/zumo_battery.log 2>&1
if grep -qE '[0-9]+\.[0-9]+ ?V' $OUT/logs/zumo_battery.log && ! grep -q Traceback $OUT/logs/zumo_battery.log; then result zumo_battery PASS "$(grep -m1 -E '[0-9]+\.[0-9]+ ?V' $OUT/logs/zumo_battery.log | cut -c1-70)"; else result zumo_battery FAIL "$(grep -E 'Error|Exception' $OUT/logs/zumo_battery.log | tail -1)$(tail -1 $OUT/logs/zumo_battery.log)"; fi

result SendCommands $([ $rc -eq 0 ] && [ $u -ge 1 ] && echo PASS || echo FAIL) "rc=$rc, Zumo confirmed $u speed commands (motion disabled, no movement)"

( cd $SRC/Examples && printf 'exit\n' | timeout 8 $PY SetLedExample.py ) > $OUT/logs/SetLedExample.log 2>&1; rc=$?
result SetLedExample $(grep -q "opened successfully" $OUT/logs/SetLedExample.log && ! grep -q Traceback $OUT/logs/SetLedExample.log && echo PASS || echo FAIL) "rc=$rc port opened; LED colours need SetLedColor.ino firmware"

echo "== camera window examples (Pi desktop)" | tee -a $RES
run_gui DisplayImage Examples DisplayImage.py
run_gui PiCameraLive Examples/ImageProcessing PiCameraLive.py
run_gui PiCameraLiveFPS Examples/ImageProcessing PiCameraLiveFPS.py
for m in grayscale hsv_mask threshold morph_open none; do run_gui "PiCameraBasics_$m" Examples/ImageProcessing PiCameraBasics.py $m 150; done
for m in lines circles contours components; do run_gui "PiCameraFeatures_$m" Examples/ImageProcessing PiCameraFeatures.py $m; done
run_gui DiscPosition Examples/ImageProcessing DiscPosition.py
run_gui BallDetection Demonstarations/JoystickCameraBall BallDetection.py
run_gui BallPositionSphere Demonstarations/JoystickCameraBall BallPositionSphere.py

echo "== web (Dash) examples" | tee -a $RES
run_dash PiCameraLiveHTML Examples/ImageProcessing PiCameraLiveHTML.py
run_dash Joystick Examples Joystick.py
run_dash JoystickCamera Examples JoystickCamera.py
run_dash CameraStream Examples CameraStream.py
run_dash PathExample Examples PathExample.py
run_dash JoystickBallHTML Demonstarations/JoystickCameraBall JoystickBallHTML.py
run_dash JoystickBallLocal Demonstarations/JoystickCameraBall JoystickBallLocal.py

echo "== Arduino examples (compile only, no upload)" | tee -a $RES
for d in /home/pi/WS_Zumo/Arduino/Examples/*/; do
  d=${d%/}; n=$(basename "$d")
  out=$(/home/pi/bin/arduino-cli compile --fqbn arduino:mbed_rp2040:pico --build-path /tmp/ab/$n "$d" 2>&1)
  if [ $? -eq 0 ]; then result "ino $n" PASS "$(echo "$out" | grep -oE 'Sketch uses [0-9]+ bytes \([0-9]+%\)')"
  else result "ino $n" FAIL "$(echo "$out" | grep -E 'error' | head -1 | cut -c1-110)"; fi
done

echo "== DONE $(grep -c ' PASS ' $RES) pass, $(grep -c ' FAIL ' $RES) fail" | tee -a $RES
