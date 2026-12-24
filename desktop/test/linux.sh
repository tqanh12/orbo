#!/bin/bash
# Runs a test of the Linux app on a screen of its own (nothing opens on yours): test/linux.sh node test/player.mjs --screen …
# Needs: xvfb openbox dbus-x11 pulseaudio imagemagick webkit2gtk-driver. Sound goes to a silent output.
set -e
export CARGO_HOME=${CARGO_HOME:-$HOME/.cargo} RUSTUP_HOME=${RUSTUP_HOME:-$HOME/.rustup}   # HOME becomes an empty folder: the app starts without data
export DISPLAY=:${ORBO_DISPLAY:-77} HOME=$(mktemp -d) XDG_RUNTIME_DIR=$(mktemp -d) LIBGL_ALWAYS_SOFTWARE=1 GDK_BACKEND=x11 NO_AT_BRIDGE=1; unset WAYLAND_DISPLAY XDG_CACHE_HOME XDG_DATA_HOME XDG_CONFIG_HOME
Xvfb "$DISPLAY" -screen 0 ${ORBO_SCREEN:-1600x1000}x24 +extension GLX >/dev/null 2>&1 & X=$!; trap 'kill $X $W 2>/dev/null; pulseaudio --kill 2>/dev/null; true' EXIT
for i in $(seq 50); do xdpyinfo >/dev/null 2>&1 && break; sleep .1; done
openbox >/dev/null 2>&1 & W=$!
pulseaudio --daemonize=yes --exit-idle-time=-1 -n -L "module-null-sink sink_name=silent" -L module-native-protocol-unix >/dev/null 2>&1 || true
dbus-run-session -- "$@"
