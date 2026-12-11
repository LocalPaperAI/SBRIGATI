#!/bin/bash
# Tier 3: Skip spawning a second session D-Bus if esinit already started it cleanly.
SESSION_BUS_FILE="/tmp/session_appmgr"
SESSION_ENV_FILE="/tmp/session_appmgr.env"
if [ -s "$SESSION_ENV_FILE" ] && grep -q "unix:" "$SESSION_ENV_FILE" 2>/dev/null; then
    exit 0
fi
rm -f "$SESSION_BUS_FILE" "$SESSION_ENV_FILE"
export PATH=/usr/sbin:/sbin:/usr/bin:/bin
export LD_LIBRARY_PATH=/app/lib
export HOME=/root
/usr/bin/dbus-daemon --session --print-address --fork > "$SESSION_BUS_FILE"
session_addr=$(cat "$SESSION_BUS_FILE")
echo "DBUS_SESSION_BUS_ADDRESS=$session_addr" > "$SESSION_ENV_FILE"
