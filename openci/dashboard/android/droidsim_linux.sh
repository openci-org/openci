#!/usr/bin/env bash
# Headless DroidSim uses the guest's EGL and GLES libraries to create Flutter surfaces.
set -euo pipefail
if ! python3 -c 'import ctypes; ctypes.CDLL("libEGL.so.1"); ctypes.CDLL("libGLESv2.so.2")' 2>/dev/null ||
   ! test -f /usr/share/glvnd/egl_vendor.d/50_mesa.json; then
  sudo -n apt-get -o Acquire::Retries=2 -qq update
  sudo -n env DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::Retries=2 -y -qq \
    --no-install-recommends install libegl1 libgles2 libegl-mesa0 libgl1-mesa-dri
fi
# Fail early if surfaceless Mesa cannot initialize, before building the APKs.
EGL_PLATFORM=surfaceless LIBGL_ALWAYS_SOFTWARE=1 python3 - <<'PY'
import ctypes as c
c.CDLL("libGLESv2.so.2")
egl = c.CDLL("libEGL.so.1")
egl.eglGetDisplay.restype = c.c_void_p
display = c.c_void_p(egl.eglGetDisplay(None))
major, minor = c.c_int(), c.c_int()
if not display or not egl.eglInitialize(display, c.byref(major), c.byref(minor)):
    raise SystemExit(f"EGL initialization failed ({egl.eglGetError():#x})")
print(f"Mesa EGL {major.value}.{minor.value} ready")
egl.eglTerminate(display)
PY
