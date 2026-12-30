#!/bin/sh
# Closes the dashboard completely and hands the screen back to the Kindle home screen.
# "stop.sh nohome" (used by start.sh) cleans up without opening the home screen.
DIR=${DASH_DIR:-/mnt/us/extensions/dashboard}
RUN=${DASH_RUN:-/var/tmp/dashboard}
PROC=${PROC:-/proc}
LOG=$RUN/dashboard.log
say() { [ -f "$LOG" ] && echo "$(date) stop: $*" >> "$LOG"; }
# Restarting the Kindle's UI (below) sends its children TERM: this script must survive that.
trap '' TERM HUP

# Every process of the dashboard except this one: loop.sh, its touch watcher (also those of an
# older copy, which would keep drawing over the screen) and whatever they started, like a
# download or the reader of the touchscreen. Those are known by the DASH_SRC that start.sh sets.
ours() {
    # One grep over all processes: one for each takes seconds on this Kindle. The file lists are
    # made first, so that the greps don't find themselves.
    set -- "$PROC"/[0-9]*/cmdline
    a=$(grep -l 'dashboard/loop.sh' "$@" 2>/dev/null)
    set -- "$PROC"/[0-9]*/environ
    b=$(grep -l 'DASH_SRC=' "$@" 2>/dev/null)
    for p in $a $b; do
        p=${p%/*}; n=${p#"$PROC"/}
        [ "$n" = "$$" ] || grep -q 'dashboard/stop.sh' "$p/cmdline" 2>/dev/null || echo "$n"
    done | sort -u
}
list=$(ours)
[ -n "$list" ] && kill $list 2>/dev/null
i=0
while [ $i -lt 3 ] && [ -n "$(ours)" ]; do sleep 1; i=$((i + 1)); done
list=$(ours)
[ -n "$list" ] && { say "killing what didn't stop:" $list; kill -9 $list 2>/dev/null; sleep 1; }
list=$(ours)
if [ -n "$list" ]; then say "still running:" $list; else say "dashboard closed"; fi
[ "$1" = nohome ] || rm -f /var/tmp/dashboard-opening  # start.sh's "still opening" mark
for f in tap tap.read pid touch.pid; do rm -f "${DIR:?}/$f" "${RUN:?}/$f"; done

# Undo everything the dashboard changed: paused UI, hidden bars, Wi-Fi, wake alarms, screensaver.
killall -CONT cvm 2>/dev/null
lipc-set-prop com.lab126.pillow disableEnablePillow enable 2>/dev/null
lipc-set-prop com.lab126.cmd wirelessEnable 1
for a in /sys/class/rtc/rtc*/wakealarm; do echo 0 > "$a"; done 2>/dev/null
lipc-set-prop com.lab126.powerd preventScreenSaver 0

if [ "$1" != nohome ]; then
    lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home
    # cvm runs the book reader. If it's gone or still paused after a few tries, books can't
    # open: restart the Kindle's UI (what KOReader does too). Takes about a minute.
    i=0; ok=""
    while [ $i -lt 5 ]; do
        sleep 1
        pid=$(pidof cvm | cut -d' ' -f1)
        state=$(sed 's/.*) //' "$PROC/${pid:-none}/stat" 2>/dev/null | cut -c1)
        case "$state" in ""|T|Z) killall -CONT cvm 2>/dev/null ;; *) ok=1; break ;; esac
        i=$((i + 1))
    done
    if [ -n "$ok" ]; then say "reader is running again"
    else say "reader is '$state': restarting the Kindle UI"; stop lab126_gui; sleep 2; start lab126_gui; fi
fi
# Keep the log's last lines, unless a computer has the Kindle as a drive.
if [ -f "$LOG" ] && [ "$(lipc-get-prop com.lab126.volumd driveModeState 2>/dev/null)" != 1 ]; then
    cp -f "$LOG" /mnt/us/extensions/dashboard/dashboard.log 2>/dev/null
fi
exit 0
