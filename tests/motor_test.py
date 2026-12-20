#!/usr/bin/env python3
"""Motor test for the ZumoPi V02 (needs tests/MotorTest firmware on the Zumo).

Put the robot UPSIDE DOWN (wheels free) or on a stand first.
Drives forward / reverse / spin left / spin right, measures each wheel from
the encoders and checks direction and speed. Always ends with a stop.
Then run motor_stopcheck.py (a separate program) to prove the wheels stopped.

    python3 motor_test.py [speed_mm_s]      (default 150, max 300)
"""
import json, sys, threading, time
import serial

PORT, BAUD = '/dev/ttyAMA10', 115200
V = min(300, int(sys.argv[1])) if len(sys.argv) > 1 else 150
TOL = 0.30                                   # measured speed within +-30 % of the command

ser = serial.Serial(PORT, BAUD, timeout=0.2)
samples, lock, running = [], threading.Lock(), True


def reader():
    while running:
        line = ser.readline().decode(errors='ignore').strip()
        if line.startswith('{'):
            try:
                d = json.loads(line)
            except ValueError:
                continue
            with lock:
                samples.append((time.time(), d))


def send(obj):
    ser.write(json.dumps(obj).encode() + b'\n')


def latest():
    with lock:
        return samples[-1][1] if samples else {}


def phase(name, vl, vr, secs=2.0):
    c0 = latest()
    t0 = time.time()
    while time.time() - t0 < secs:            # keep sending: the firmware stops after 300 ms
        send({"vl": vl, "vr": vr})
        time.sleep(0.1)
    c1 = latest()
    with lock:                                 # steady part: last 1 s
        s = [d for t, d in samples if t > time.time() - 1.0]
    mL = sum(d['vL'] for d in s) / len(s)
    mR = sum(d['vR'] for d in s) / len(s)
    dcL, dcR = c1['cL'] - c0['cL'], c1['cR'] - c0['cR']

    def ok(cmd, meas, dc):
        if cmd == 0:
            return abs(meas) < 5
        return (meas * cmd > 0) and abs(meas - cmd) <= TOL * abs(cmd) and dc * cmd > 0
    good = ok(vl, mL, dcL) and ok(vr, mR, dcR)
    print(f"{'PASS' if good else 'FAIL'}  {name:10s} cmd L{vl:+4d} R{vr:+4d} | measured "
          f"L{mL:+6.0f} R{mR:+6.0f} mm/s | encoder counts L{dcL:+6d} R{dcR:+6d} | "
          f"output L{c1['pL']:+4d} R{c1['pR']:+4d}", flush=True)
    return good


threading.Thread(target=reader, daemon=True).start()
results = []
try:
    time.sleep(1.0)
    d = latest()
    if d.get('fw') != 'MotorTest':
        sys.exit("MotorTest firmware not running on the Zumo (no 'fw':'MotorTest' in its messages)")
    print(f"motor battery {d.get('bat')} V, test speed {V} mm/s", flush=True)
    results = [phase('forward', V, V), phase('reverse', -V, -V),
               phase('spin left', -V, V), phase('spin right', V, -V)]
finally:
    for _ in range(5):
        send({"stop": 1})
        time.sleep(0.05)
    print("stop sent", flush=True)
    time.sleep(0.5)
    running = False
    time.sleep(0.3)
    ser.close()
print(f"RESULT: {sum(results)}/{len(results)} phases passed")
sys.exit(0 if results and all(results) else 1)
