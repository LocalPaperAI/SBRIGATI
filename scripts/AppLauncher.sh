#!/bin/bash
# Tier 1: Fast AppLauncher wrapper for Gen5W_L
# - Enables Qt 5.4.1 V4 JIT (removes stock QV4_FORCE_INTERPRETER=1 / QV4_NO_SSA=1)
# - Runs AppLauncher with remain threshold 1 (requires /rw_data/applaunch-config.json)
# - Pauses AppLauncher (Groups 2-7) while Group 1 renders Home (6.6s failsafe for Apollo Lake)

export QV4_MM_MAX_CHUNK_SIZE=16384
export LD_LIBRARY_PATH=/app/lib:/navi/navi/Lib
export LD_PRELOAD=/usr/lib/libEGL.so.1
export XDG_RUNTIME_DIR=/var/run/user/root
export QT_QPA_PLATFORM=wayland

cd /app/bin
/usr/bin/nice -n -10 /app/bin/AppLauncher 1 &
L_PID=$!

(
    # Wait up to 3.6s for Group 1 core apps to be spawned by AppLauncher
    i=0
    while [ $i -lt 120 ]; do
        [ -n "$(/bin/pidof AppHomeScreen 2>/dev/null)" ] && \
        [ -n "$(/bin/pidof AppStandbyClock 2>/dev/null)" ] && \
        [ -n "$(/bin/pidof UserProfileManager 2>/dev/null)" ] && break
        sleep 0.03
        i=$((i+1))
    done

    # Pause AppLauncher while Group 1 renders its first frame (max 6.6s failsafe)
    eb=$(/bin/pidof early-background 2>/dev/null)
    if [ -n "$eb" ] && kill -0 "$L_PID" 2>/dev/null; then
        kill -STOP "$L_PID" 2>/dev/null
        i=0
        while [ $i -lt 220 ] && kill -0 "$eb" 2>/dev/null; do
            sleep 0.03
            i=$((i+1))
        done
        kill -CONT "$L_PID" 2>/dev/null
    fi
) </dev/null >/dev/null 2>&1 &
