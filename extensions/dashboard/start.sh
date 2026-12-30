#!/bin/sh
# Starts the dashboard. It runs from a copy in /var/tmp (the Kindle's internal memory), so
# plugging the Kindle into a computer, which takes /mnt/us away from the Kindle, can't
# pull the scripts out from under it. The log is kept with the copy and copied back to
# /mnt/us/extensions/dashboard/dashboard.log whenever the Kindle isn't a USB drive.
SRC=/mnt/us/extensions/dashboard
RUN=/var/tmp/dashboard
LOG=$RUN/dashboard.log
OPENING=/var/tmp/dashboard-opening  # when the last start began; loop.sh removes it at its first screen
FB=/dev/fb0
note() { /mnt/us/koreader/fbink -q -m -M -h -S 3 " $1 " >/dev/null 2>&1; }
# Tapped again while it is still opening: starting over would only make the wait longer.
# (The library redraws itself after each tap, so put the loading screen back over it.)
now=$(date +%s)
age=$((now - $(cat "$OPENING" 2>/dev/null || echo 0)))
if [ "$age" -ge 0 ] && [ "$age" -lt 180 ]; then
    if [ "$age" -lt 15 ] || grep -q 'dashboard/loop.sh' "/proc/$(cat "$RUN/pid" 2>/dev/null)/cmdline" 2>/dev/null; then
        note "Still opening..."
        echo "$(date) tapped again after $age s: still opening" >> "$LOG"
        ( sleep 5
          [ -f "$OPENING" ] && [ -s "$RUN/loading.fb" ] && cat "$RUN/loading.fb" > "$FB" && "$RUN/fbink-text" -q -f -s ) >/dev/null 2>&1 &
        exit 0
    fi
fi
echo "$now" > "$OPENING"
note "Opening..."
DASH_DIR=$SRC sh "$SRC/stop.sh" nohome
# The last run's log, to see what happened before a restart.
[ -s "$LOG" ] && cp -f "$LOG" "$SRC/dashboard-previous.log" 2>/dev/null
# Fresh copy of the scripts and icons. The last run's data (weather, snow, surf, tide) is put
# back after it, so a failed first refresh shows that instead of nothing.
KEEP=/var/tmp/dashboard-data
mkdir -p "$KEEP"
for f in weather.csv snow.txt surf.txt tide.txt; do [ -s "$RUN/$f" ] && cp -f "$RUN/$f" "$KEEP/"; done
rm -rf "$RUN" && mkdir -p "$RUN" && cp -r "$SRC"/* "$RUN"/
cp -f "$KEEP"/* "$RUN"/ 2>/dev/null
# FBInk too: KOReader's draws text, the jailbreak's (libkh) also draws the icons.
cp -f /mnt/us/koreader/fbink "$RUN/fbink-text" 2>/dev/null
cp -f /mnt/us/libkh/bin/fbink "$RUN/fbink-image" 2>/dev/null
rm -f "$LOG"
{
    echo "$(date) start.sh"
    echo "--- cgroups before"; cat /proc/$$/cgroup
} > "$LOG" 2>&1
# Leave the library's cgroups: the Kindle can kill everything in an app's cgroup when the
# app closes, which would stop the dashboard with the Kindle UI still paused.
awk '$3 == "cgroup" { print $2 }' /proc/mounts | while read -r m; do
    [ -w "$m/tasks" ] && echo $$ > "$m/tasks" 2>/dev/null
done
{ echo "--- cgroups after"; cat /proc/$$/cgroup; } >> "$LOG" 2>&1
cp -f "$LOG" "$SRC/dashboard.log" 2>/dev/null
export DASH_DIR=$RUN DASH_SRC=$SRC
if command -v setsid >/dev/null 2>&1; then
    setsid nohup sh "$RUN/loop.sh" >> "$LOG" 2>&1 &
else
    nohup sh "$RUN/loop.sh" >> "$LOG" 2>&1 &
fi
