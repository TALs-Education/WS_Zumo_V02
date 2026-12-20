// =====================================================================
//  MotorTest.ino - motor / encoder test firmware for the ZumoPi V02
//  (maintenance tool, not a student example)
//
//  Like Teleoperate, but driven entirely from the Pi - NO button press:
//    {"vl":150,"vr":150}   wheel speeds in mm/s (capped to +-MAX_SPEED)
//    {"stop":1}            stop now
//  Safety:
//    - motors are off at power-up and only move while commands keep coming
//    - no command for CMD_TIMEOUT_MS (300 ms) -> motors off
//    - speeds capped at MAX_SPEED (300 mm/s)
//  Every 100 ms it sends on the UART (GP28/GP29, 115200):
//    {"x":..,"y":..,"theta":..,"vL":..,"vR":..,"cL":..,"cR":..,"pL":..,"pR":..,"bat":..}
//    cL/cR = raw encoder counts, pL/pR = motor output actually applied (-400..400)
//  so a separate program can prove the wheels have stopped (counts constant, output 0).
//  Test script on the Pi: tests/motor_test.py   Afterwards upload Teleoperate again.
// =====================================================================
#include <Pololu3piPlus2040.h>
#include <Scheduler.h>
#include <ArduinoJson.h>
#include "Odometry.h"

Motors motors;
Encoders encoders;
UART myUART(28, 29);

Odometry odom(37.5, 75, 12, 98);   // wheel 37.5 mm, gear 75, 12 CPR, track 98 mm
int lastRightCount = 0, lastLeftCount = 0;
long countLeft = 0, countRight = 0;      // accumulated raw encoder counts

const int MAX_SPEED = 300;               // mm/s
const unsigned long CMD_TIMEOUT_MS = 300;
volatile int desiredLeft = 0, desiredRight = 0;
volatile unsigned long lastCommandTime = 0;
volatile bool active = false;            // true while commands keep arriving
int outLeft = 0, outRight = 0;           // motor output applied (-400..400)

const float Kp = 1.0, Ki = 2.5;          // same PI gains as Teleoperate
float intLeft = 0, intRight = 0;

const int BATTERY_ADC_PIN = 26;
const float BATTERY_DIVIDER = 9.2;
float batteryVoltage = 0;

int clampSpeed(int v) { return v > MAX_SPEED ? MAX_SPEED : (v < -MAX_SPEED ? -MAX_SPEED : v); }

void stopMotors() {
  active = false;
  desiredLeft = desiredRight = 0;
  intLeft = intRight = 0;
  outLeft = outRight = 0;
  motors.setSpeeds(0, 0);
}

void pollUART() {
  static String buf = "";
  while (myUART.available()) {
    char c = myUART.read();
    if (c == '\n') {
      buf.trim();
      if (buf.length() > 0) {
        StaticJsonDocument<128> doc;
        if (!deserializeJson(doc, buf)) {
          if (doc.containsKey("stop")) {
            stopMotors();
            Serial.println("STOP command");
          } else if (doc.containsKey("vl") && doc.containsKey("vr")) {
            desiredLeft = clampSpeed(doc["vl"]);
            desiredRight = clampSpeed(doc["vr"]);
            lastCommandTime = millis();
            active = true;
          }
        }
      }
      buf = "";
    } else if (buf.length() < 120) {
      buf += c;
    }
  }
  yield();
}

void controlTask() {
  static unsigned long last = micros();
  unsigned long now = micros();
  if (now - last >= 10000UL) {
    unsigned long dt = now - last; last = now;
    int r = encoders.getCountsRight(), l = encoders.getCountsLeft();
    int dR = r - lastRightCount, dL = l - lastLeftCount;
    lastRightCount = r; lastLeftCount = l;
    countRight += dR; countLeft += dL;
    odom.update(dR, dL, dt);

    if (active && millis() - lastCommandTime > CMD_TIMEOUT_MS) {
      stopMotors();
      Serial.println("command timeout - motors off");
    }
    if (!active) {
      motors.setSpeeds(0, 0);
    } else {
      float s = dt / 1000000.0;
      float eL = desiredLeft - odom.v_left, eR = desiredRight - odom.v_right;
      intLeft += eL * s; intRight += eR * s;
      float oL = Kp * eL + Ki * intLeft, oR = Kp * eR + Ki * intRight;
      outLeft  = (int)constrain(oL, -400, 400);
      outRight = (int)constrain(oR, -400, 400);
      motors.setSpeeds(outLeft, outRight);
    }
  }
  yield();
}

void sendTask() {
  static unsigned long last = 0;
  if (millis() - last >= 100) {
    last = millis();
    float v = analogRead(BATTERY_ADC_PIN) / 4095.0 * 3.3 * BATTERY_DIVIDER;
    batteryVoltage = batteryVoltage < 0.1 ? v : batteryVoltage + 0.05 * (v - batteryVoltage);
    StaticJsonDocument<256> doc;
    doc["x"] = odom.posX; doc["y"] = odom.posY; doc["theta"] = odom.theta * 57.2958;
    doc["vL"] = odom.v_left; doc["vR"] = odom.v_right;
    doc["cL"] = countLeft; doc["cR"] = countRight;
    doc["pL"] = outLeft; doc["pR"] = outRight;
    doc["bat"] = round(batteryVoltage * 100) / 100.0;
    doc["fw"] = "MotorTest";
    char out[256];
    size_t n = serializeJson(doc, out, sizeof(out));
    myUART.write((const uint8_t*)out, n);
    myUART.write((const uint8_t*)"\n", 1);
  }
  yield();
}

void setup() {
  motors.setSpeeds(0, 0);
  Serial.begin(115200);
  myUART.begin(115200, SERIAL_8N1);
  pinMode(BATTERY_ADC_PIN, INPUT);
  analogReadResolution(12);
  lastRightCount = encoders.getCountsRight();
  lastLeftCount = encoders.getCountsLeft();
  Serial.println("MotorTest firmware: commands from the Pi, no button needed");
  Scheduler.startLoop(pollUART);
  Scheduler.startLoop(controlTask);
  Scheduler.startLoop(sendTask);
}

void loop() { yield(); }
