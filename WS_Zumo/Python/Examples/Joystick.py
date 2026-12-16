#!/usr/bin/python3
# Joystick teleoperation of the Zumo (firmware: Arduino/Examples/Teleoperate).
# Open http://<robot IP>:8500 in a browser. Shows the wheel speeds and both batteries:
# the Pi battery (X1200 UPS) and the Zumo motor battery (sent by Teleoperate.ino).
# Needs zumo_battery.py in the same folder.
import threading
import os
import signal
import serial
import time
import math
import json
import numpy as np
from collections import deque
import logging

# Suppress Flask/werkzeug HTTP request logging
logging.getLogger('werkzeug').setLevel(logging.ERROR)

# Dash imports
import dash
import dash_daq as daq
from dash import html
from dash import dcc
import plotly.graph_objs as go

from zumo_battery import PiBatteryMonitor, zumo_battery_from_msg, battery_text

# Gauge colours: red below 20 %, yellow below 40 %
GAUGE_COLORS = {"gradient": False, "ranges": {"#d62728": [0, 20], "#ffbf00": [20, 40], "#2ca02c": [40, 100]}}

class ZumoApp:
    def __init__(self, serial_port, external_stylesheets):
        # Open the serial port with the proper baud rate.
        self.ser = serial.Serial(serial_port, 115200)
        self.zumo_angle = 0
        self.zumo_speed = 0
        self.closing_event = threading.Event()
        self.transmit_thread = threading.Thread(target=self.transmit_data)
        self.receive_thread = threading.Thread(target=self.receive_data)
        self.lock = threading.Lock()
        self.last_messages = []

        self.received_values = deque(maxlen=500)

        # Batteries: the Pi's is read in a background thread, the Zumo's comes in its messages
        self.pi_battery = PiBatteryMonitor(period=2.0)
        self.zumo_battery = (None, None)   # (volts, percent)

        self.app = dash.Dash(__name__, external_stylesheets=external_stylesheets)
        self.create_layout()

        self.file = open('recorded_messages.txt', 'a')

    def start(self):
        self.transmit_thread.start()
        self.receive_thread.start()
        self.pi_battery.start()
        self.app.run(port=8500, host='0.0.0.0', debug=False, use_reloader=False)

    def transmit_data(self):
        while not self.closing_event.is_set() and self.ser.isOpen:
            with self.lock:
                # Compute joystick components based on current angle and force.
                # We assume the force (zumo_speed) is normalized, scaling by 200.
                joy_y = math.sin(math.radians(self.zumo_angle)) * self.zumo_speed * 200
                joy_x = math.cos(math.radians(self.zumo_angle)) * self.zumo_speed * 200

            # Simple mixing: left = joy_y + joy_x, right = joy_y - joy_x.
            left_velocity = joy_y + joy_x
            right_velocity = joy_y - joy_x

            # Pack velocities into JSON using keys 'vl' and 'vr'
            command = {"vl": left_velocity, "vr": right_velocity}
            msg = json.dumps(command) + "\n"
            self.ser.write(msg.encode('ascii'))
            # Commented out console message for sent data
            # print("Sent:", msg.strip())
            time.sleep(0.1)

    def receive_data(self):
        while not self.closing_event.is_set() and self.ser.isOpen:
            if self.ser.in_waiting > 0:
                c = self.ser.readline().decode("ascii", errors="replace").strip()
                with self.lock:
                    self.last_messages.append(c)
                    if len(self.last_messages) > 3:
                        self.last_messages.pop(0)
                    try:
                        bat = zumo_battery_from_msg(json.loads(c))
                        if bat[0] is not None:
                            self.zumo_battery = bat
                    except (ValueError, AttributeError):
                        pass
                # Commented out console message for received data
                # print("Received:", c)
                self.file.write(c + "\n")
            else:
                time.sleep(0.05)

    def create_layout(self):
        self.app.layout = html.Div([
            html.Button("Close", id="close-button", style={'width': '100%'}),
            html.Div([
                html.Div([
                    daq.Joystick(id='my-joystick', label="Zumo Joystick", angle=0, size=250),
                ], style={'flex': '1'}),
                html.Div([
                    html.Div(id='joystick-output'),
                    html.Div(id='incoming-messages', style={'marginTop': '10px'}),
                ], style={'flex': '1'}),
                # Battery panel: Pi (X1200 UPS) and Zumo motor battery
                html.Div([
                    html.Div([
                        daq.Gauge(id='pi-battery-gauge', label='Pi battery', min=0, max=100, value=0,
                                  units='%', showCurrentValue=False, size=140, color=GAUGE_COLORS),
                        html.Div(id='pi-battery-text', style={'textAlign': 'center', 'fontSize': '14px', 'fontWeight': 'bold'}),
                    ], style={'flex': '1'}),
                    html.Div([
                        daq.Gauge(id='zumo-battery-gauge', label='Zumo motor battery', min=0, max=100, value=0,
                                  units='%', showCurrentValue=False, size=140, color=GAUGE_COLORS),
                        html.Div(id='zumo-battery-text', style={'textAlign': 'center', 'fontSize': '14px', 'fontWeight': 'bold'}),
                    ], style={'flex': '1'}),
                ], style={'flex': '1', 'display': 'flex'}),
            ], style={
                'display': 'flex',
                'justify-content': 'center',
                'align-items': 'center',
            }),
            dcc.Graph(id='live-plot'),
            dcc.Interval(id='interval-component', interval=0.1*1000, n_intervals=0),
            dcc.Interval(id='battery-interval', interval=1000, n_intervals=0),
            html.Div(id='hidden-div', style={'display': 'none'})
        ])

        self.app.callback(
            [dash.dependencies.Output('pi-battery-gauge', 'value'),
             dash.dependencies.Output('pi-battery-text', 'children'),
             dash.dependencies.Output('zumo-battery-gauge', 'value'),
             dash.dependencies.Output('zumo-battery-text', 'children')],
            [dash.dependencies.Input('battery-interval', 'n_intervals')]
        )(self.update_batteries)

        self.app.callback(
            dash.dependencies.Output('joystick-output', 'children'),
            [dash.dependencies.Input('my-joystick', 'angle'),
             dash.dependencies.Input('my-joystick', 'force')]
        )(self.update_output)

        self.app.callback(
            dash.dependencies.Output('incoming-messages', 'children'),
            [dash.dependencies.Input('joystick-output', 'children')]
        )(self.update_incoming_messages)

        self.app.callback(
            dash.dependencies.Output('live-plot', 'figure'),
            [dash.dependencies.Input('interval-component', 'n_intervals')]
        )(self.update_plot)
         
        self.app.callback(
            dash.dependencies.Output('hidden-div', 'children'),
            [dash.dependencies.Input('close-button', 'n_clicks')]
        )(self.close_button_clicked)

    def update_output(self, angle, force):
        with self.lock:
            self.zumo_angle = angle if isinstance(angle, (int, float)) else 0
            self.zumo_speed = force if isinstance(force, (int, float)) else 0

        return [f'Angle is {angle}',
                html.Br(),
                f'Force is {force}']
    
    def update_batteries(self, _):
        pi = self.pi_battery.latest
        with self.lock:
            zumo_v, zumo_pct = self.zumo_battery
        pi_text = battery_text(pi["voltage"], pi["percent"], pi["external_power"])
        zumo_text = battery_text(zumo_v, zumo_pct) if zumo_v is not None \
            else "no data (needs the new Teleoperate firmware)"
        return pi["percent"] or 0, pi_text, zumo_pct or 0, zumo_text

    def update_incoming_messages(self, _):
        with self.lock:
            last_messages = self.last_messages.copy()
        return html.Div([html.P(message) for message in last_messages])

    def update_plot(self, n_intervals):
        if self.closing_event.is_set():
            raise dash.exceptions.PreventUpdate

        with self.lock:
            last_messages = self.last_messages.copy()

        if last_messages:
            try:
                data_msg = json.loads(last_messages[-1])
                # Use the correct keys from the incoming JSON.
                left_velocity = data_msg.get("vL", 0)
                right_velocity = data_msg.get("vR", 0)
                values = [left_velocity, right_velocity]
            except Exception:
                try:
                    values = list(map(float, last_messages[-1].split(',')))
                except Exception:
                    values = [0, 0]
            self.received_values.append(values)

        if self.received_values:
            data = np.array(self.received_values).T
            # Use variable names for the legend.
            variable_names = ["vL", "vR"]
            traces = [
                go.Scatter(
                    x=list(range(len(data[0]))),
                    y=data[i],
                    mode='lines',
                    name=variable_names[i] if i < len(variable_names) else f'value{i+1}'
                ) for i in range(len(data))
            ]
            layout = go.Layout(
                xaxis=dict(range=[0, len(data[0])]),
                yaxis=dict(range=[min(min(d) for d in data), max(max(d) for d in data)]),
                title='Live Plot of Incoming Messages'
            )
        else:
            traces = []
            layout = go.Layout(title='Live Plot of Incoming Messages')
        return {'data': traces, 'layout': layout}

    def close(self):
        self.closing_event.set()
        self.pi_battery.stop()
        self.file.close()

    def close_button_clicked(self, n_clicks):
        if n_clicks is not None and n_clicks > 0:
            self.close()
            time.sleep(1)
            self.stop()

    def stop(self):
        # Werkzeug >= 2.1 has no shutdown hook: stop like Ctrl+C (handled in main())
        os.kill(os.getpid(), signal.SIGINT)

def main():
    external_stylesheets = ['https://codepen.io/chriddyp/pen/bWLwgP.css']
    serial_port = '/dev/ttyAMA10'
    zumo_app = ZumoApp(serial_port, external_stylesheets)

    try:
        zumo_app.start()
    except KeyboardInterrupt:
        print("Ctrl+C detected, stopping the application.")
        zumo_app.close()

if __name__ == "__main__":
    main()
