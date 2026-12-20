#!/usr/bin/env python3
"""Independent stop check for the ZumoPi V02 motors.

Sends NOTHING; listens to the Zumo for 3 s and proves the wheels are stopped:
encoder counts do not change, wheel speeds are ~0 and (with the MotorTest
firmware) the motor output applied is 0. If not, it sends a stop itself
and checks again. Works with MotorTest and Teleoperate firmware.
Exit code 0 = stopped.
"""
import json, sys, time
import serial

PORT, BAUD, SECS = '/dev/ttyAMA10', 115200, 3.0


def listen(ser):
    ser.reset_input_buffer()
    t0, s = time.time(), []
    while time.time() - t0 < SECS:
        line = ser.readline().decode(errors='ignore').strip()
        if line.startswith('{'):
            try:
                s.append(json.loads(line))
            except ValueError:
                pass
    return s


def check(s):
    if len(s) < 10:
        return False, f"only {len(s)} messages from the Zumo in {SECS:.0f} s"
    vmax = max(max(abs(d.get('vL', 0)), abs(d.get('vR', 0))) for d in s)
    info = [f"{len(s)} msgs", f"max |speed| {vmax:.1f} mm/s"]
    ok = vmax < 3
    if 'cL' in s[0]:                                   # MotorTest firmware
        dcL = s[-1]['cL'] - s[0]['cL']; dcR = s[-1]['cR'] - s[0]['cR']
        pmax = max(max(abs(d['pL']), abs(d['pR'])) for d in s)
        info += [f"encoder change L{dcL:+d} R{dcR:+d}", f"max motor output {pmax}"]
        ok = ok and dcL == 0 and dcR == 0 and pmax == 0
    else:                                              # Teleoperate: odometry position
        dx = abs(s[-1]['x'] - s[0]['x']); dy = abs(s[-1]['y'] - s[0]['y'])
        info += [f"position change {dx:.1f}/{dy:.1f} mm"]
        ok = ok and dx < 1 and dy < 1
    return ok, ", ".join(info)


ser = serial.Serial(PORT, BAUD, timeout=0.2)
ok, info = check(listen(ser))
print(("STOPPED      " if ok else "NOT STOPPED  ") + info, flush=True)
if not ok:
    for _ in range(20):
        ser.write(b'{"stop":1}\n{"vl":0,"vr":0}\n')
        time.sleep(0.05)
    ok, info = check(listen(ser))
    print(("STOPPED after extra stop  " if ok else "STILL NOT STOPPED - switch the motor power off  ") + info, flush=True)
ser.close()
sys.exit(0 if ok else 1)
