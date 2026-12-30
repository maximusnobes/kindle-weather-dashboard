#!/bin/sh
# Fetches the weather over Wi-Fi and draws the dashboard with FBInk, forever.
# Adapted from re-kindle (abdenourgnx) for a Kindle Basic 3 (10th gen) on firmware 5.18,
# jailbroken with SpiderCat: hard-float FBInk from KOReader, touchscreen on event2,
# Redwood City in °F / mph / inches, and a six-tile bottom card instead of prayer times.
# Pauses the Kindle's own UI (cvm) and its top/bottom pop-up bars (pillow) so nothing
# draws over it; tapping "‹ Exit" or the place name at the top left runs stop.sh, which
# brings them back and goes to the home screen.
# To save battery, between refreshes Wi-Fi is off and the Kindle is suspended (the e-ink
# keeps showing the dashboard); an RTC alarm wakes it for the next refresh. Taps don't
# work while it sleeps: the power button wakes it for IDLE seconds of tabs/Home.

# ---------------------------------------------------------------- Tuning knobs
PLACE="Redwood City"
LAT=37.4852
LON=-122.2364
TIMEZONE="America%2FLos_Angeles"
PAUL_DATE="2026-01-01"      # CHANGE ME: the day Paul left (YYYY-MM-DD). Day 0 is that day.
INTERVAL=3600               # seconds between weather refreshes (forecasts update about hourly)
RETRY=300                   # after a failed refresh try again this soon, then after 2x and 4x that,
                            # then back to INTERVAL
EXTRA_EVERY=10800           # seconds between Kirkwood / surf / tide refreshes (3 hours)
NIGHT="1 7"                 # local hours with no refreshes: from 01:00 it sleeps until 07:00
                            # (empty = refresh all night)
IDLE=20                     # seconds after the last touch (or a power-button wake) before going
                            # back to Today and to sleep
WIFI_WAIT=75                # longest wait for Wi-Fi to bring data after turning it on
WIFI_KICK=25                # not connected after this many seconds: turn Wi-Fi off and on once
SLEEP=1                     # 1 = suspend between refreshes, 0 = stay awake (Wi-Fi still goes off)
TOUCH=/dev/input/event2     # touchscreen device (cyttsp5_mt on this Kindle)
# Touch, while awake (press the power button to wake it): tap the right half or swipe left
# for 10 days, tap the left half or swipe right for Today, tap Exit (or hold a finger down)
# to leave.
HOLD=3                      # seconds a finger must stay down to exit to the Kindle home screen
SWIPE=100                   # pixels sideways that make a touch a swipe instead of a tap
EXIT_X=290                  # a tap left of this x and above EXIT_Y exits: it covers the Exit button
EXIT_Y=56                   # and the place name that render.awk draws there
EDGE_TOP=130                # other taps above this y or below EDGE_BOTTOM are ignored: the Kindle's
EDGE_BOTTOM=690             # own menus live at the top and bottom edges, so keep taps in the middle
FONT=""                     # leave empty to pick a Kindle system font automatically
FONT_BOLD=""
GREY=BLACK                  # colour of secondary text: BLACK, or a grey from GRAY1 (darkest) to GRAYE

# Bottom-card sources
SNOW_LAT=38.6849            # Kirkwood
SNOW_LON=-120.0654
SNOW_ELEV=2600              # metres (Kirkwood runs from about 2,380 m at the base to 3,010 m)
SURF_LAT=37.595             # Linda Mar, Pacifica
SURF_LON=-122.505
TIDE_STATION=9414131        # NOAA Pillar Point Harbor (Half Moon Bay); 9414290 = San Francisco

DIR=${DASH_DIR:-/mnt/us/extensions/dashboard}  # overridable for a Mac rehearsal
POWER_STATE=${POWER_STATE:-/sys/power/state}
RTC=${RTC:-/sys/class/rtc}
FB=${FB:-/dev/fb0}
OPENING=${OPENING:-/var/tmp/dashboard-opening}  # start.sh's mark, removed at the first real screen
# This Kindle runs hard-float firmware; the FBInk shipped with KOReader is built for it.
# start.sh copies it next to this script, because USB drive mode takes /mnt/us away.
for FBINK in "$DIR/fbink-text" /mnt/us/koreader/fbink "$DIR/bin/fbink"; do [ -x "$FBINK" ] && break; done
# KOReader's build can't draw images; the one the jailbreak installs in libkh can.
for FBIMG in "$DIR/fbink-image" /mnt/us/libkh/bin/fbink ""; do [ -x "$FBIMG" ] && break; done
U="temperature_unit=fahrenheit&wind_speed_unit=mph&precipitation_unit=inch"
URL="http://api.open-meteo.com/v1/forecast?latitude=$LAT&longitude=$LON&timezone=$TIMEZONE&$U&forecast_days=10&format=csv&current=temperature_2m,weather_code,relative_humidity_2m,is_day,apparent_temperature,wind_speed_10m&hourly=temperature_2m,weather_code,precipitation_probability,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,sunrise,sunset"
SNOW_URL="https://api.open-meteo.com/v1/forecast?latitude=$SNOW_LAT&longitude=$SNOW_LON&elevation=$SNOW_ELEV&timezone=$TIMEZONE&$U&format=csv&current=temperature_2m,snow_depth&hourly=snowfall&past_hours=24&forecast_hours=1"
SURF_URL="https://marine-api.open-meteo.com/v1/marine?latitude=$SURF_LAT&longitude=$SURF_LON&timezone=$TIMEZONE&length_unit=imperial&format=csv&current=wave_height,swell_wave_height,swell_wave_period,swell_wave_direction"

fetch() {
    curl -s -f -m 15 -o "$1" "$URL" 2>/dev/null || wget -q -T 15 -O "$1" "$URL"
}

# One bottom-card source: download $2 into $1.csv, turn it into key,value lines with
# extras.awk (kind $1) and keep them in $1.txt. A failed download keeps the old $1.txt.
fetch_part() {
    curl -s -S -f -m 20 -o "$DIR/$1.csv" "$2" || { echo "$(date) $1: fetch failed"; return 1; }
    awk -v kind="$1" -f "$DIR/extras.awk" "$DIR/$1.csv" > "$DIR/$1.new"
    if [ -s "$DIR/$1.new" ]; then mv -f "$DIR/$1.new" "$DIR/$1.txt"; else echo "$(date) $1: unexpected reply"; return 1; fi
}

# Kirkwood, surf and tides, every EXTRA_EVERY seconds while Wi-Fi is on anyway. Fails if any did.
# $1 = local date (YYYY-MM-DD), from the weather data (the Kindle's clock is UTC).
fetch_extras() {
    bad=0
    fetch_part snow "$SNOW_URL" || bad=1
    fetch_part surf "$SURF_URL" || bad=1
    fetch_part tide "https://api.tidesandcurrents.noaa.gov/api/prod/datagetter?product=predictions&station=$TIDE_STATION&datum=MLLW&time_zone=lst_ldt&units=english&interval=hilo&format=csv&begin_date=$(echo "$1" | tr -d -)&range=48" || bad=1
    return $bad
}

# The bottom card's inputs in one file for render.awk: the downloaded parts plus today's
# fun holiday from holidays.txt ("MM-DD,Name" lines, first match wins). $1 = local date.
build_extra() {
    md=$(echo "$1" | cut -c6-10)
    {
        cat "$DIR/snow.txt" "$DIR/surf.txt" "$DIR/tide.txt" 2>/dev/null
        h=$(grep "^$md," "$DIR/holidays.txt" 2>/dev/null | head -1 | cut -d, -f2-)
        [ -n "$h" ] && echo "holiday,$h"
    } > "$DIR/extra.txt"
}

pick_font() {  # first /usr/java/lib/fonts TTF matching one of the patterns, in order
    for want in "$@"; do
        f=$(ls /usr/java/lib/fonts 2>/dev/null | grep -i '\.ttf$' | grep -vi italic | grep -i -e "$want" | head -1)
        [ -n "$f" ] && { echo "/usr/java/lib/fonts/$f"; return; }
    done
}

# render.awk's commands for a tab. $1 = tab, $2 = awake, $3 = part ("badge" or "loading").
render() {
    awk -v place="$PLACE" -v stale="$stale" -v utc="$good_utc" -v clock="$(date -u +%H%M)" -v tab="$1" -v batt="$batt" -v paul="$PAUL_DATE" -v awake="$2" -v part="$3" \
        -f "$DIR/render.awk" "${data:-$DIR/weather.csv}" "$DIR/extra.txt"
}

# Runs render.awk's commands (see the top of render.awk) through FBInk, into the framebuffer
# only: nothing shows until a refresh (fbink -s). eips can't do that: it shows each icon at once.
# Every text argument goes after "--" so a leading "-" (like -4°) isn't read as an option.
paint() {
    while IFS='|' read -r kind a b c d e f text; do
        case "$kind" in
        R)  case "$e" in B) bg=BLACK ;; W) bg=WHITE ;; *) bg=$e ;; esac
            "$FBINK" -q -b -B "$bg" -k "top=$b,left=$a,width=$c,height=$d" ;;
        I)  if [ "$images" = 1 ]; then "$FBIMG" -q -b -g "file=$DIR/icons/$a.png,x=$b,y=$c" >/dev/null
            else eips -g "$DIR/icons/$a.png" -x "$b" -y "$c" >/dev/null; fi ;;
        T)  font=$FONT; [ "$a" = B ] && font=$FONT_BOLD
            set -- -q -b -O
            case "$f" in *c*) set -- "$@" -m ;; esac
            case "$f" in *i*) set -- "$@" -h ;; esac
            case "$f" in *g*) set -- "$@" -C "$GREY" ;; esac
            "$FBINK" "$@" -t "regular=$font,px=$b,top=$e,left=$c,right=$d" -- "$text" ;;
        esac
    done
}

# Draws the tabs ($1, or both) ahead of time and keeps each as a copy of the framebuffer ($DIR/<tab>.fb), so
# a tap only has to copy one back. A tab whose commands haven't changed is left alone.
build() {
    [ "$images" = 1 ] || return
    for t in ${1:-today 10d}; do
        render "$t" 0 > "$DIR/$t.new"
        [ -s "$DIR/$t.fb" ] && cmp -s "$DIR/$t.new" "$DIR/$t.cmd" && continue
        t0=$(date +%s)
        "$FBINK" -q -b -k
        paint < "$DIR/$t.new"
        # An empty .fb means "no saved picture": show() then draws the tab directly.
        if cat "$FB" > "$DIR/$t.fb" 2>/dev/null; then mv -f "$DIR/$t.new" "$DIR/$t.cmd"; else : > "$DIR/$t.fb"; fi
        [ "$t" = "$drawn_tab" ] && drawn_tab=""
        echo "$(date) prepared $t in $(($(date +%s) - t0)) s"
    done
    # The framebuffer should hold what the screen shows, in case anything else refreshes it.
    [ -n "$drawn_tab" ] && [ -s "$DIR/$drawn_tab.fb" ] && cat "$DIR/$drawn_tab.fb" > "$FB"
}

# Puts $tab on the screen, with the Awake badge if $awake. -w waits until the panel has
# finished: suspending mid-update would leave a half-drawn screen until the next refresh.
show() {
    if [ "$draw" = draw_eips ]; then draw_eips
    elif [ -s "$DIR/$tab.fb" ]; then
        cat "$DIR/$tab.fb" > "$FB"
        [ "$awake" = 1 ] && render "$tab" 1 badge | paint
        if [ "$drawn_tab" = "$tab" ]; then  # only the badge changed
            if [ "$awake" = 1 ]; then "$FBINK" -q -s "$BADGE"; else "$FBINK" -q -w -s "$BADGE"; fi
        elif [ "$awake" = 1 ] && [ -n "$drawn" ]; then "$FBINK" -q -s  # a tap: no flash, faster
        else "$FBINK" -q -f -s -w; fi
    else  # no saved picture: draw it now
        "$FBINK" -q -b -k
        render "$tab" "$awake" | paint
        "$FBINK" -q -f -s -w
    fi
    drawn_tab=$tab; drawn="$tab $awake"
    echo "$(date) showed $tab, awake $awake"
}
BADGE="top=8,left=288,width=200,height=36"  # the header area that the Awake badge changes

# The first screen, within seconds of opening: the last run's weather if it is from today, or a
# message, with "Updating…" in the header. The download that follows can take over a minute, and
# without this the library stays on the screen as if nothing had happened.
loading() {
    if [ "$draw" = draw_eips ]; then eips 1 2 "Getting the weather..." >/dev/null; return; fi
    here=$(date -u -d "@$(($(date +%s) + $(utc_offset)))" +%Y-%m-%d 2>/dev/null)
    was=$(sed -n 5p "$DIR/weather.csv" 2>/dev/null | cut -c1-10)
    if [ -n "$here" ] && [ "$here" = "$was" ]; then data=""; build_extra "$was"; else data=/dev/null; fi
    "$FBINK" -q -b -k
    render today 0 loading | paint
    data=""
    cat "$FB" > "$DIR/loading.fb" 2>/dev/null
    "$FBINK" -q -f -s -w
    echo "$(date) showed the loading screen, last weather from ${was:-never}"
}

draw_eips() {  # fallback when FBInk can't run: plain text
    eips -c
    eips 1 2 "FBInk failed to start" >/dev/null
    eips 1 4 "$(sed -n 5p "$DIR/weather.csv" 2>/dev/null | cut -d, -f1,2)" >/dev/null
    eips 1 23 "Tap the top-left corner to exit" >/dev/null
}

# Reads raw touch events (16 bytes each on this 32-bit Kindle), as many as are waiting at a
# time: one dd and od for a burst instead of for every event. Fields after od:
# sec sec usec usec type code value value. Finger down/up is BTN_TOUCH (type 1, code 330);
# positions are ABS_MT_POSITION_X/Y (type 3, codes 53/54) in screen pixels, sent before or after
# BTN_TOUCH in the same report (type 0 ends a report) and left out when they haven't changed.
# Each touch is judged when the finger lifts: Exit or a hold -> stop.sh (Home); swipe or tap ->
# writes the wanted tab to $DIR/tap for the main loop, which does all the drawing ("-" just
# keeps it awake). The device stays open on fd 3: evdev only queues events for an open reader.
watch_touch() {
    x=-1; y=-1; fx=-1; fy=-1; sx=-1; sy=-1; t0=0; down=0
    while :; do
        set -- $(dd bs=1024 count=1 2>/dev/null <&3 | od -v -An -t d2)
        [ $# -ge 8 ] || { sleep 1; continue; }
        while [ $# -ge 8 ]; do
            touch_event "$@"
            shift 8
        done
    done
}
touch_event() {
    case "$5 $6" in
    "0 0") fx=-1; fy=-1 ;;
    "3 53") x=$7; fx=$7; [ "$down" = 1 ] && [ "$sx" -lt 0 ] && sx=$7 ;;
    "3 54") y=$7; fy=$7; [ "$down" = 1 ] && [ "$sy" -lt 0 ] && sy=$7 ;;
    "1 330")
        secs=$((($1 & 65535) | (($2 & 65535) << 16)))
        if [ "$7" = 1 ]; then down=1; sx=$fx; sy=$fy; t0=$secs; return; fi
        [ "$down" = 1 ] || return
        down=0
        [ "$sx" -ge 0 ] || sx=$x
        [ "$sy" -ge 0 ] || sy=$y
        [ "$sx" -ge 0 ] && [ "$sy" -ge 0 ] || return
        held=$((secs - t0)); dx=$((x - sx)); adx=${dx#-}; dy=$((y - sy)); ady=${dy#-}
        t=-
        if [ "$held" -ge "$HOLD" ] && [ "$adx" -lt "$SWIPE" ]; then t=exit
        elif [ "$dx" -le "-$SWIPE" ]; then t=10d
        elif [ "$dx" -ge "$SWIPE" ]; then t=today
        elif [ "$sx" -lt "$EXIT_X" ] && [ "$sy" -lt "$EXIT_Y" ] && [ "$ady" -lt 40 ]; then t=exit
        elif [ "$sy" -ge "$EDGE_TOP" ] && [ "$sy" -le "$EDGE_BOTTOM" ]; then
            if [ "$sx" -lt 300 ]; then t=today; else t=10d; fi
        fi
        echo "$(date) touch x=$sx->$x y=$sy->$y held=$held -> $t"
        if [ "$t" = exit ]; then sh "$DIR/stop.sh"; exit 0; fi
        echo "$t" > "$DIR/tap" ;;
    esac
}

echo $$ > "$DIR/pid"
# If this script is stopped by anything other than stop.sh, hand the Kindle back instead
# of leaving its UI paused (which looks like a frozen Kindle).
cleanup() {
    echo "$(date) stopped by signal $1: giving the screen back to the Kindle"
    [ -f "$DIR/touch.pid" ] && kill "$(cat "$DIR/touch.pid")" 2>/dev/null
    killall -CONT cvm 2>/dev/null
    lipc-set-prop com.lab126.pillow disableEnablePillow enable 2>/dev/null
    lipc-set-prop com.lab126.cmd wirelessEnable 1 2>/dev/null
    lipc-set-prop com.lab126.powerd preventScreenSaver 0 2>/dev/null
    for a in "$RTC"/rtc*/wakealarm; do echo 0 > "$a"; done 2>/dev/null
    save_log
    exit 1
}
trap 'cleanup TERM' TERM
trap 'cleanup HUP' HUP
trap 'cleanup INT' INT
echo "$(date) starting, fbink $FBINK"
[ -n "$FONT" ] || FONT=$(pick_font 'ember.*regular' 'helvetica.*55' 'helvetica.*roman' 'futura.*book' 'futura.*medium' 'caecilia.*55' 'caecilia.*roman' '.')
[ -n "$FONT_BOLD" ] || FONT_BOLD=$(pick_font 'ember.*bold' 'helvetica.*75' 'helvetica.*bold' 'futura.*bold' 'caecilia.*75' 'caecilia.*bold')
[ -n "$FONT_BOLD" ] || FONT_BOLD=$FONT
echo "fonts: $FONT / $FONT_BOLD"
if "$FBINK" -e > /dev/null 2>&1 && [ -n "$FONT" ]; then draw=draw_fbink; else draw=draw_eips; echo "fbink or fonts unavailable, using eips"; fi
# Drawing ahead of time needs an FBInk that can draw icons without showing them.
images=0
if [ "$draw" = draw_fbink ] && [ -n "$FBIMG" ] && "$FBIMG" -q -b -g "file=$DIR/icons/sun-48.png,x=0,y=0" >/dev/null 2>&1; then images=1
else echo "no FBInk with images: screens are drawn on demand"; fi
# How long to sleep between looks for a tap: 0.2 s if this sleep takes fractions.
if sleep 0.1 2>/dev/null; then TICK=0.2; TICKS=5; else TICK=1; TICKS=1; fi

# Let the library close cleanly before the UI is paused.
sleep 5
# Only pause the Kindle UI when the Home button can work; otherwise there'd be no way back.
# (A failed "exec 3<" would end this shell, so check the device first.)
if [ -c "$TOUCH" ] && [ -r "$TOUCH" ] && exec 3< "$TOUCH"; then
    # The top/bottom pop-up bars (quick settings) are drawn by pillow, not cvm: switch
    # them off too, or a tap near the edges opens them over the dashboard.
    lipc-set-prop com.lab126.pillow disableEnablePillow disable 2>/dev/null
    killall -STOP cvm 2>/dev/null
    watch_touch &
    echo $! > "$DIR/touch.pid"
else
    echo "$(date) can't open $TOUCH: Kindle UI left running, no Home button"
fi

# Plugged into a computer or charger: never suspend then (suspending drops the USB
# connection), and leave /mnt/us alone while the computer has it as a drive.
drive_mode() { [ "$(lipc-get-prop com.lab126.volumd driveModeState 2>/dev/null)" = 1 ]; }
plugged() { drive_mode || [ "$(lipc-get-prop com.lab126.powerd isCharging 2>/dev/null)" = 1 ]; }
# The log lives with the running copy; a copy goes to the Kindle drive when it's safe.
save_log() { [ -n "$DASH_SRC" ] && ! drive_mode && cp -f "$DIR/dashboard.log" "$DASH_SRC/dashboard.log" 2>/dev/null; }

wifi() { lipc-set-prop com.lab126.cmd wirelessEnable "$1" 2>/dev/null; }

# The Kindle's power manager (powerd) doesn't know that this script suspends the Kindle itself.
# If the RTC alarm wakes it while powerd is in any state but "active", powerd suspends or
# hibernates it again within seconds, in the middle of a refresh. So: make powerd active, and
# keep it there, before suspending and right after waking.
power_state() { lipc-get-prop com.lab126.powerd state 2>/dev/null; }
hold_awake() {
    lipc-set-prop com.lab126.powerd preventScreenSaver 1 2>/dev/null
    was=$(power_state)
    case "$was" in active|"") return ;; esac
    [ "$was" = readyToSuspend ] && lipc-set-prop com.lab126.powerd deferSuspend 900 2>/dev/null
    lipc-set-prop com.lab126.powerd wakeUp 1 2>/dev/null
    sleep 1
    # Still not active: press the power button in software, which wakes it from the other states.
    [ "$(power_state)" = active ] || { lipc-set-prop com.lab126.powerd powerButton 1 2>/dev/null; sleep 1; }
    lipc-set-prop com.lab126.powerd preventScreenSaver 1 2>/dev/null
    echo "$(date) powerd was $was, now $(power_state)"
}

# Wi-Fi on, fetch once it's connected (or give up after WIFI_WAIT), Wi-Fi off. Sets stale=1 if
# there's no new weather and again=1 if anything is missing and worth an early retry.
refresh() {
    hold_awake
    wifi 1
    t0=$(date +%s); began=$t0; last=$t0; kicked=0; naps=0; stale=1; again=1
    while :; do
        now=$(date +%s)
        # A jump in the clock means the Kindle slept anyway: start the wait over.
        if [ $((now - last)) -gt 90 ] && [ "$naps" -lt 3 ]; then
            naps=$((naps + 1)); echo "$(date) slept $((now - last)) s during the refresh: starting over"
            hold_awake; wifi 1; now=$(date +%s); t0=$now; kicked=0
        fi
        last=$now; waited=$((now - t0))
        net=$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null)
        if [ "$net" = CONNECTED ] || [ -z "$net" ] || [ "$waited" -ge $((WIFI_WAIT - 20)) ]; then
            if fetch "$DIR/weather.new" && grep -q '^time' "$DIR/weather.new"; then
                mv "$DIR/weather.new" "$DIR/weather.csv"
                stale=0; again=0; good_utc=$(date -u +%H%M)
                day=$(sed -n 5p "$DIR/weather.csv" | cut -c1-10)
                if [ "$(date +%s)" -ge "$extra_due" ]; then
                    if fetch_extras "$day"; then extra_due=$(($(date +%s) + EXTRA_EVERY)); else again=1; fi
                fi
                break
            fi
        elif [ "$waited" -ge "$WIFI_KICK" ] && [ "$kicked" = 0 ]; then
            kicked=1; echo "$(date) Wi-Fi is $net after $waited s: turning it off and on"
            wifi 0; sleep 2; wifi 1
        fi
        [ "$waited" -ge "$WIFI_WAIT" ] && { echo "$(date) fetch failed for $waited s, Wi-Fi $net"; break; }
        sleep 1
    done
    wifi 0
    [ -f "$DIR/weather.csv" ] || : > "$DIR/weather.csv"
    build_extra "$(sed -n 5p "$DIR/weather.csv" | cut -c1-10)"
    batt=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
    echo "$(date) refreshed in $(($(date +%s) - began)) s, stale $stale, battery $batt%"
}

# Sets wait_s, the seconds to the next refresh: INTERVAL, or sooner for the first three after a
# failure ($tries counts them).
next_wait() {
    if [ "$again" = 0 ]; then tries=0; wait_s=$INTERVAL; return; fi
    tries=$((tries + 1))
    case "$tries" in 1) wait_s=$RETRY ;; 2) wait_s=$((RETRY * 2)) ;; 3) wait_s=$((RETRY * 4)) ;; *) wait_s=$INTERVAL ;; esac
}

utc_offset() { o=$(sed -n 2p "$DIR/weather.csv" 2>/dev/null | cut -d, -f4); echo "${o:-0}"; }

# Epoch of the next weather refresh after epoch $1: $2 (or INTERVAL) seconds later, or the end
# of NIGHT if that falls inside it. Local time = UTC (the Kindle's clock) + the forecast's offset.
next_refresh() {
    set -- $(($1 + ${2:-$INTERVAL})) $NIGHT
    awk -v n="$1" -v off="$(utc_offset)" -v a="$2" -v b="$3" 'BEGIN {
        l = n + off; h = int((l % 86400) / 3600)
        if (a != "" && (a > b ? h >= a || h < b : h >= a && h < b)) {
            t = l - l % 86400 + b * 3600; if (t <= l) t += 86400; n = t - off
        }
        printf "%d\n", n }'
}

# Suspends until epoch $1 (RTC alarm) or the power button, whichever comes first.
# After 3 suspends in a row that fail or return at once, stays awake for good (SLEEP=0).
suspend_until() {
    left=$(($1 - $(date +%s)))
    [ "$left" -gt 10 ] || { sleep 1; return; }  # too close to bother: don't spin the loop
    hold_awake
    for a in "$RTC"/rtc*/wakealarm; do echo 0 > "$a" && echo "+$left" > "$a"; done 2>/dev/null
    sync
    t0=$(date +%s)
    if echo mem > "$POWER_STATE" && [ $(($(date +%s) - t0)) -ge 3 ]; then
        fails=0
        now=$(date +%s)
        echo "$(date) slept $((now - t0)) of $left s, powerd $(power_state)"
        hold_awake
        # Woken well before the alarm: the power button. Give the user IDLE seconds.
        [ "$now" -lt $(($1 - 10)) ] && touched=$now
    else
        fails=$((fails + 1))
        echo "$(date) suspend failed ($fails)"
        [ "$fails" -ge 3 ] && { SLEEP=0; echo "$(date) can't suspend: staying awake between refreshes"; }
    fi
}

# Waits up to $1 seconds, less if a tap comes in.
wait_tap() {
    i=$(($1 * TICKS))
    while [ "$i" -gt 0 ] && [ ! -f "$DIR/tap" ]; do sleep $TICK; i=$((i - 1)); done
}

# One loop does all the drawing, so the touch watcher never draws over it.
# Awake, it looks for taps all the time; once idle on Today it sleeps until the next refresh.
drawn=""; drawn_tab=""; check=0; rest=0; tries=0; batt=""
tab=today; touched=$(date +%s); due=0; extra_due=0; stale=0; again=0; good_utc=""; fails=0
rm -f "${DIR:?}/tap"
: > "$DIR/today.fb"; : > "$DIR/10d.fb"           # no saved pictures yet
[ -f "$DIR/extra.txt" ] || : > "$DIR/extra.txt"  # awk needs it to exist
# Keep powerd from blanking the screen or suspending on its own timer while we are awake.
lipc-set-prop com.lab126.powerd preventScreenSaver 1
batt=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
loading
while :; do
    now=$(date +%s)
    if [ -f "$DIR/tap" ] && mv -f "$DIR/tap" "$DIR/tap.read" 2>/dev/null; then
        touched=$now
        t=$(cat "$DIR/tap.read")
        case "$t" in today|10d) tab=$t ;; esac
    fi
    [ $((now - touched)) -ge "$IDLE" ] && tab=today
    # Awake (after a touch or the power button) shows a badge in the header.
    awake=0; [ $((now - touched)) -lt "$IDLE" ] && awake=1
    if [ "$now" -ge "$due" ]; then
        refresh
        next_wait
        due=$(next_refresh "$(date +%s)" "$wait_s")
        echo "$(date) next refresh in $(((due - $(date +%s)) / 60)) min"
        [ -n "$drawn" ] || awake=1  # just opened: time to use the tabs before it sleeps
        build "$tab"; rest=1        # the other tab once this one is on the screen
        [ "$images" = 1 ] || drawn_tab=""
        check=0
    fi
    if [ "$drawn" != "$tab $awake" ] || [ "$drawn_tab" != "$tab" ]; then
        first=$drawn
        show
        [ -n "$first" ] || { rm -f "$OPENING"; touched=$(date +%s); }
        save_log
    fi
    if [ "$rest" = 1 ]; then
        rest=0; build
        [ "$awake" = 1 ] && touched=$(date +%s)
        continue
    fi
    # Woken early: the badge is up, so there's time to redraw what the clock changed (the next tide).
    if [ "$check" = 1 ]; then check=0; build; continue; fi
    if [ "$SLEEP" = 1 ] && [ "$awake" = 0 ]; then
        if plugged; then
            [ "$said_plugged" = 1 ] || echo "$(date) plugged in: staying awake (no suspend)"
            said_plugged=1; wait_tap 5
        else
            said_plugged=0
            echo "$(date) idle: sleeping until the next refresh"
            save_log
            suspend_until "$due"
            [ "$touched" -ge "$now" ] && check=1
        fi
    else
        wait_tap 1
    fi
done
