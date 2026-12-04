#!/usr/bin/env python3
"""Stellt die virtuelle Kamera eines Android-Emulators an einen Ort: so laesst
sich der Scan dort live mit einer Karte pruefen.

Emulator starten mit
  emulator -avd <name> -grpc 8570 -virtualscene-poster wall=fototest/fotos/p01.jpg
Dann die Kamera vor das Wandposter stellen (die Karte steht danach aufrecht
im Rahmen der App):
  python3 tool/emulator_kamera.py rot 0 -150 90
  python3 tool/emulator_kamera.py pos -1.520 -0.03 4.342
Zurueck in den Raum: rot 0 0 0 und pos 0 0 0.

Aufruf: emulator_kamera.py pos|rot x y z   (Lage in Metern, Drehung in Grad)
Anderer Port als 8570: Umgebungsvariable GRPC."""
import os, struct, subprocess, sys, tempfile
kind = {'pos': 0, 'rot': 1}[sys.argv[1]]
floats = b''.join(struct.pack('<f', float(v)) for v in sys.argv[2:5])
param = b'\x0a' + bytes([len(floats)]) + floats
msg = b'\x08' + bytes([kind]) + b'\x1a' + bytes([len(param)]) + param
with tempfile.NamedTemporaryFile(delete=False) as f:
    f.write(b'\x00' + struct.pack('>I', len(msg)) + msg)
out = subprocess.run(['curl', '-s', '-m', '8', '-o', '/dev/null', '-D', '-', '--http2-prior-knowledge',
                      '-H', 'content-type: application/grpc', '-H', 'te: trailers', '--data-binary', '@' + f.name,
                      'http://127.0.0.1:%s/android.emulation.control.EmulatorController/setPhysicalModel' % os.environ.get('GRPC', '8570')],
                     capture_output=True, text=True)
print(' '.join(l.strip() for l in out.stdout.splitlines() if 'grpc-status' in l) or 'keine Antwort')
