#!/bin/sh
# Mac-side check of render.awk and extras.awk against fixed data: sh extensions/dashboard/check.sh
cd "$(dirname "$0")" || exit 1
fixture() {  # Redwood City, °F / mph / inches, local time UTC-8, current time 09:45 on Wed 11 Nov 2026
    printf 'latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation\r\n37.49,-122.24,7.0,-28800,America/Los_Angeles,GMT-8\r\n\r\n'
    printf 'time,temperature_2m (°F),weather_code (wmo code),relative_humidity_2m (%%),is_day (),apparent_temperature (°F),wind_speed_10m (mp/h)\n2026-11-11T09:45,61.2,0,54,1,59.1,7.3\n\n'
    printf 'time,temperature_2m (°F),weather_code (wmo code),precipitation_probability (%%),is_day ()\n'
    awk 'BEGIN { for (h = 0; h < 48; h++) printf "2026-11-%02dT%02d:00,-3.6,999,,%d\n", 11 + int(h / 24), h % 24, (h % 24 >= 7 && h % 24 < 17) }'
    printf '\ntime,weather_code (wmo code),temperature_2m_max (°F),temperature_2m_min (°F),precipitation_probability_max (%%),precipitation_sum (inch),sunrise (iso8601),sunset (iso8601)\n'
    printf '2026-11-11,0,66.0,47.0,5,0.0,2026-11-11T06:47,2026-11-11T17:01\n2026-11-12,3,63.0,49.0,0,0.0,,\n'
    printf '2026-11-13,63,59.0,50.0,62,0.21,,\n2026-11-14,61,57.0,48.0,30,0.02,,\n'
    awk 'BEGIN { for (d = 15; d <= 20; d++) printf "2026-11-%02d,0,64.0,45.0,0,0.0,,\n", d }'
}
extra() {
    printf 'snow_new,6\nsnow_depth,41\nsnow_temp,24\nwave,4.1\nperiod,12\ndir,WNW\n'
    printf 'tide,2026-11-11 04:39,L\ntide,2026-11-11 10:37,H\ntide,2026-11-11 18:09,L\ntide,2026-11-12 01:11,H\n'
    printf 'holiday,Example Day, with a comma\n'
}
X=$(mktemp); extra > "$X"; E=$(mktemp); : > "$E"
render() { awk -v place="Redwood City" -v batt=87 -v paul=2026-06-21 "$@"; }  # call as: render -v var=... -f render.awk files
out=$(fixture | render -v stale=0 -v utc=1704 -v clock=1745 -f render.awk - "$X")
fail=0
expect() { printf '%s\n' "$1" | grep -qF -- "$2" || { echo "missing: $2"; fail=1; }; }
expect "$out" "|c|‹ Exit"
expect "$out" "T|B|22|114|310|16||Redwood City"
expect "$out" "||87%"
expect "$out" "|g|Updated 9:04 am"           # device UTC 17:04 - 8 h, 12-hour clock
awake=$(fixture | render -v utc=1704 -v awake=1 -f render.awk - "$X")
expect "$awake" "R|292|12|192|30|B"          # awake badge replaces the update time
expect "$awake" "|ci|Awake · tap or swipe"
case "$awake" in *"Updated "*) echo "awake screen still shows the update time"; fail=1 ;; esac
badge=$(fixture | render -v awake=1 -v part=badge -f render.awk - "$X")
expect "$badge" "|ci|Awake · tap or swipe"
[ "$(printf '%s\n' "$badge" | grep -c .)" = 3 ] || { echo "part=badge should print the badge only"; fail=1; }
expect "$out" "||61°"
expect "$out" "|cg|Feels like 59° · Humidity 54%"
expect "$out" "|g|5% rain · 7 mph"
expect "$out" "|cg|10am"                    # first hourly slot after 09:45
expect "$out" "|cg|1pm"
# Bottom card
expect "$out" "R|20|653|560|1|GRAYA"        # rule between the two rows of tiles
expect "$out" "|cg|Days since Paul left"
expect "$out" "|c|143"                       # 21 June to 11 November
day0=$(fixture | render -v paul=2026-11-11 -f render.awk - "$X")
expect "$day0" "T|B|64|20|393|552|c|0"       # the day itself is day 0
expect "$out" "|c|Example Day, with a comma"
expect "$out" "|c|6:47 am"
expect "$out" "|c|5:01 pm"
expect "$out" "|c|6\" new"
expect "$out" "|cg|41\" base · 24°"
expect "$out" "|c|4.1 ft"
expect "$out" "|cg|12s WNW"
expect "$out" "|cg|High 10:37 am"            # next tide after 09:45
late=$(fixture | render -v utc=1704 -v clock=0300 -f render.awk - "$X")  # 19:00 local
expect "$late" "|cg|High 1:11 am"            # tomorrow's first tide
bare=$(fixture | render -v utc=1704 -f render.awk - "$E")
expect "$bare" "|cg|Just a regular Wednesday"
expect "$bare" "|cg|No data yet"
expect "$(fixture | awk -v place=X -v paul=CHANGEME -f render.awk - "$E")" "Set PAUL_DATE"
case "$out" in *"km/h"*|*" mm"*) echo "metric units left over"; fail=1 ;; esac
# 10-day tab
week=$(fixture | render -v stale=0 -v utc=1704 -v tab=10d -f render.awk - "$X")
expect "$week" "T|B|22|300|20|60|c|10 days"
expect "$week" "|c|‹ Exit"
expect "$week" "||Redwood City"
expect "$week" "|g|dry"
expect "$week" "|g|0.2 in"
expect "$week" "|g|<0.1 in"
[ "$(printf '%s\n' "$week" | grep -c '^I|dots-')" = 10 ] || { echo "10d tab should have 10 rows"; fail=1; }
empty=$(printf "" | render -f render.awk)
expect "$empty" "|c|‹ Exit"                 # there's a way out without any data
expect "$empty" "No weather data yet"

# extras.awk on the three downloads
tide=$(printf 'Date Time, Prediction, Type\n2026-11-11 00:23,4.105,H\n2026-11-11 04:39,2.924,L\n' | awk -v kind=tide -f extras.awk)
expect "$tide" "tide,2026-11-11 00:23,H"
expect "$tide" "tide,2026-11-11 04:39,L"
snow=$(printf 'latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation\n38.68,-120.07,2600.0,-28800,America/Los_Angeles,GMT-8\n\ntime,temperature_2m (°F),snow_depth (m)\n2026-11-11T09:45,23.6,1.04\n\ntime,snowfall (inch)\n2026-11-10T10:00,1.5\n2026-11-11T09:00,4.4\n2026-11-11T10:00,9.0\n' | awk -v kind=snow -f extras.awk)
expect "$snow" "snow_temp,24"
expect "$snow" "snow_depth,41"              # 1.04 m
expect "$snow" "snow_new,6"                 # 10:00 is after 09:45, so not counted
surf=$(printf 'latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation\n37.6,-122.6,0.0,-28800,America/Los_Angeles,GMT-8\n\ntime,wave_height (ft),swell_wave_height (ft),swell_wave_period (s),swell_wave_direction (°)\n2026-11-11T09:45,4.13,3.5,12.3,290\n' | awk -v kind=surf -f extras.awk)
expect "$surf" "wave,4.1"
expect "$surf" "period,12"
expect "$surf" "dir,WNW"
expect "$(printf 'latitude\n0\n\ntime,wave_height (m)\n2026-11-11T09:45,2.02\n' | awk -v kind=surf -f extras.awk)" "wave,6.6"

# Battery scheduling from loop.sh: hourly refreshes, none at night.
eval "$(sed -n '/^utc_offset()/p;/^next_refresh()/,/^}/p' loop.sh)"
DIR=$(mktemp -d); fixture > "$DIR/weather.csv"  # UTC-8
INTERVAL=3600; NIGHT="1 7"
same() { [ "$1" = "$2" ] || { echo "$3: got $1, want $2"; fail=1; }; }
same "$(next_refresh 1794419100)" 1794422700 "09:45 local -> 10:45"
same "$(next_refresh 1794385800)" 1794409200 "00:30 local -> 07:00"
same "$(next_refresh 1794419100 300)" 1794419400 "early retry after 5 minutes"
same "$(next_refresh 1794387300 300)" 1794409200 "no early retries at night"
eval "$(sed -n '/^next_wait()/,/^}/p' loop.sh)"
RETRY=300; tries=0; again=1; waits=""
for i in 1 2 3 4; do next_wait; waits="$waits $wait_s"; done
again=0; next_wait
same "$waits $wait_s $tries" " 300 600 1200 3600 3600 0" "retry steps"
# The touch watcher: raw events in, what it decides out.
eval "$(sed -n '/^HOLD=/p;/^SWIPE=/p;/^E[XD][A-Z]*_[XYTB]/p;/^touch_event()/,/^}/p' loop.sh)"
sh() { echo "exit" > "$DIR/tap"; }  # stands in for stop.sh
ev() { touch_event "$t" 0 0 0 "$1" "$2" "$3" 0; }
touch_at() {  # x y seconds end-x end-y; $order = where BTN_TOUCH comes in the first report
    t=100; [ "$order" = first ] && ev 1 330 1
    ev 3 53 "$1"; ev 3 54 "$2"
    [ "$order" = first ] || ev 1 330 1
    ev 0 0 0
    if [ "$1 $2" != "$4 $5" ]; then ev 3 53 "$4"; ev 3 54 "$5"; ev 0 0 0; fi
    t=$((100 + $3)); ev 1 330 0; ev 0 0 0
}
judge() {  # want, then touch_at's arguments
    for order in first last; do
        x=-1; y=-1; fx=-1; fy=-1; sx=-1; sy=-1; t0=0; down=0
        : > "$DIR/tap"; want=$1
        got=$( (touch_at "$2" "$3" "$4" "$5" "$6") > /dev/null; cat "$DIR/tap")
        same "$got" "$want" "touch $2,$3 to $5,$6 for $4 s, BTN_TOUCH $order"
    done
}
judge exit 60 24 0 60 24        # the Exit button
judge exit 200 26 0 203 28      # the place name
judge - 60 24 0 62 200          # pulling the Kindle's own menu down from the top
judge - 400 24 0 400 24         # the update time
judge - 60 75 0 60 75           # the Today label
judge today 100 400 0 100 400
judge 10d 500 400 0 500 400
judge 10d 500 400 0 200 410     # swipes
judge today 200 400 0 500 390
judge exit 300 400 3 305 402    # hold
unset -f sh
rm -rf "${DIR:?}" "$X" "$E"
load=$(fixture | render -v place="Redwood City" -v part=loading -f render.awk - /dev/null)
expect "$load" "|Updating…"
load=$(render -v place="Redwood City" -v part=loading -f render.awk /dev/null /dev/null)
expect "$load" "|Getting the weather…"
expect "$load" "|‹ Exit"
# Everything must fit on the 600x800 screen.
printf '%s\n%s\n%s\n' "$out" "$week" "$load" | awk -F'|' '
    $1 == "R" { x = $2; y = $3; r = $2 + $4; b = $3 + $5 }
    $1 == "I" { n = split($2, p, "-"); w = h = p[n] + 0; if ($2 ~ /^dots/) { w = 110; h = 14 }
                x = $3; y = $4; r = $3 + w; b = $4 + h }
    $1 == "T" { x = $4; y = $6; r = 600 - $5; b = $6 + $3 * 1.2 }
    x < 0 || y < 0 || r > 600 || b > 800 { print "off screen: " $0; bad = 1 }
    END { exit bad }' || fail=1
# The header: Exit, the place name and the update time or badge mustn't touch. Widths from
# Helvetica Bold's advances, plus 10% because the Kindle's Amazon Ember may run wider.
printf '%s\n' "$out" | awk -F'|' '
    function wide(s, px,   i, c, w) {
        for (i = 1; i <= length(s); i++) { c = substr(s, i, 1); w += c ~ /[ilt ]/ ? 0.33 : c ~ /[wmRCW]/ ? 0.8 : 0.61 }
        return w * px * 1.1
    }
    $1 == "R" && $2 == 20 && $3 == 9 { button = $2 + $4 }
    $8 == "Redwood City" { from = $4; to = $4 + wide($8, $3); room = 600 - $5 }
    END { if (button + 5 > from || to > room || to > 288) { print "header overlap: button to " button ", place " from "-" to " of " room; exit 1 } }' || fail=1
[ $fail = 0 ] && echo ok || exit 1
