#!/usr/bin/env python3
"""Teleoperate firmware test (robot UPSIDE DOWN): virtual button A + communication timeout.

1. {"enable":1} -> the Zumo reports "en":1 (motion on, no button press)
2. drive forward 2 s, sending commands every 100 ms
3. stop sending (simulated link loss) -> wheels must stop within ~0.5 s timeout
4. {"enable":0} -> "en":0, and speed commands are then ignored
Ends with enable 0. Run motor_stopcheck.py afterwards.
"""
import json, sys, threading, time
import serial

ser = serial.Serial('/dev/ttyAMA10', 115200, timeout=0.2)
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


def send(o):
    ser.write(json.dumps(o).encode() + b'\n')


def last():
    with lock:
        return samples[-1][1] if samples else {}


def report(name, ok, info):
    print(f"{'PASS' if ok else 'FAIL'}  {name:28s} {info}", flush=True)
    return ok


threading.Thread(target=reader, daemon=True).start()
res = []
try:
    time.sleep(1.0)
    d = last()
    if 'en' not in d:
        sys.exit("Zumo does not report 'en': new Teleoperate firmware not running")
    print(f"motor battery {d.get('bat')} V ({d.get('batPct')} %), motion at start: {d['en']}", flush=True)

    send({"enable": 1}); time.sleep(0.4)
    res.append(report("virtual button: enable", last().get('en') == 1, f"en={last().get('en')}"))

    t0 = time.time()
    while time.time() - t0 < 2.0:
        send({"vl": 150, "vr": 150}); time.sleep(0.1)
    d = last()
    res.append(report("drive forward 150 mm/s", d['vL'] > 100 and d['vR'] > 100,
                      f"measured L{d['vL']:+.0f} R{d['vR']:+.0f} mm/s"))

    t_stop = time.time()                       # link loss: no more commands
    stopped_at = None
    while time.time() - t_stop < 2.0:
        d = last()
        if stopped_at is None and abs(d['vL']) < 5 and abs(d['vR']) < 5:
            stopped_at = time.time() - t_stop
        time.sleep(0.05)
    res.append(report("communication timeout", stopped_at is not None and stopped_at < 1.2,
                      f"wheels stopped {stopped_at:.2f} s after the last command"
                      if stopped_at is not None else "wheels did NOT stop"))

    send({"enable": 0}); time.sleep(0.4)
    res.append(report("virtual button: disable", last().get('en') == 0, f"en={last().get('en')}"))
    t0 = time.time()
    while time.time() - t0 < 1.5:
        send({"vl": 150, "vr": 150}); time.sleep(0.1)
    d = last()
    res.append(report("commands ignored when off", abs(d['vL']) < 5 and abs(d['vR']) < 5,
                      f"measured L{d['vL']:+.0f} R{d['vR']:+.0f} mm/s"))
finally:
    for _ in range(5):
        send({"vl": 0, "vr": 0}); send({"enable": 0}); time.sleep(0.05)
    time.sleep(0.4)
    running = False; time.sleep(0.3); ser.close()
print(f"RESULT: {sum(res)}/{len(res)} passed")
sys.exit(0 if res and all(res) else 1)
