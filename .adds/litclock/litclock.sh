#!/bin/sh
export PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/bin
# KFMon execvp()s the whole action string as ONE path, so it launches us via the
# shebang (no "/bin/sh" prefix). Re-exec a CR-free copy so a CRLF save can't break us.
[ "$1" = _go ] || { tr -d '\r' < "$0" > /tmp/litclock-run.sh 2>/dev/null && exec /bin/sh /tmp/litclock-run.sh _go ; exit 2 ; }

# Literary Clock -- KFMon + onboard edition.
# Stops Nickel, takes over the eInk framebuffer and shows a book quote matching the
# current minute. Exit = one short press of the power button -> clean sync + reboot.

LITDIR=/mnt/onboard/.adds/litclock
KOREADER=/mnt/onboard/.adds/koreader
LOG="$LITDIR/litclock.log"

# Defaults, overridden by litclock.conf if present.
WEATHER_ENABLED=1
CITY=Tartu
NTP_ENABLED=1
[ -f "$LITDIR/litclock.conf" ] && . "$LITDIR/litclock.conf"

# LITDIR exists and is writable, so this redirect can't fail (a failing redirect on
# the special builtin `exec` is what would abort ash with status 2).
exec >> "$LOG" 2>&1
set -x
echo "=== litclock starting $(date) ==="

FBINK="$KOREADER/fbink"
CSV="$LITDIR/quotes.csv"
SIZES="$LITDIR/screensizes.csv"
FONTS="$KOREADER/fonts/noto"
REG="$FONTS/NotoSerif-Regular.ttf"
BOLD="$FONTS/NotoSerif-Bold.ttf"
ITAL="$FONTS/NotoSerif-Italic.ttf"
BOLDITAL="$FONTS/NotoSerif-BoldItalic.ttf"
WEATHER_CACHE=/tmp/litclock_weather

# Clean exit: a short power press syncs the FAT and reboots back to Nickel. A forced
# long-hold power-off is unclean and can corrupt the FAT userstore, so we avoid it.
reboot_now() {
    echo "=== power button pressed -> clean reboot $(date) ===" >> "$LOG"
    sync; sync
    /sbin/reboot 2>/dev/null || reboot
}

# Read one 16-byte input_event (32-bit layout) and reboot on a KEY_POWER (code 116)
# press. Other events are ignored, so this is safe to run on any input device.
#   bytes: [0-7]=timeval [8-9]=type [10-11]=code [12-15]=value
watch_power() {
    set +x   # input devices are chatty; keep the log clean
    _dev=$1
    while :; do
        _rec=$(dd if="$_dev" bs=16 count=1 2>/dev/null | od -An -tu1)
        [ -z "$_rec" ] && { sleep 1; continue; }
        # shellcheck disable=SC2086
        set -- $_rec
        [ $# -lt 16 ] && continue
        _type=$(( $9 + ${10} * 256 ))
        _code=$(( ${11} + ${12} * 256 ))
        _val=${13}
        if [ "$_type" -eq 1 ] && [ "$_code" -eq 116 ] && [ "$_val" -ne 0 ]; then
            reboot_now
        fi
    done
}

# Best-effort NTP sync if enabled and WiFi is already up.
if [ "$NTP_ENABLED" = 1 ] && ping -c 1 -W 2 pool.ntp.org > /dev/null 2>&1; then
    ntpd -nqp pool.ntp.org 2>/dev/null
    echo "time synced $(date)"
fi

# Takeover: stop Nickel and the hindenburg watchdog so we own the framebuffer.
# Killing hindenburg is what prevents the ~1-minute watchdog reboot.
sync
killall -q -TERM nickel hindenburg sickel fickel 2>/dev/null
t=0
while pkill -0 nickel 2>/dev/null; do
    [ "$t" -ge 20 ] && break
    usleep 250000
    t=$((t + 1))
done
rm -f /tmp/nickel-hardware-status
echo "nickel stack stopped $(date)"

# Landscape orientation (reset automatically on the next reboot).
echo 0 > /sys/class/graphics/fb0/rotate 2>/dev/null

# Power-button watcher on every input device (first KEY_POWER wins) = our exit.
if command -v od >/dev/null 2>&1; then
    for _d in /dev/input/event*; do
        [ -e "$_d" ] || continue
        watch_power "$_d" &
    done
    echo "power-button watcher(s) started $(date)"
else
    echo "WARN: 'od' not found; power-button exit unavailable -- reboot manually"
fi

# Resolve the drawing area (landscape WxH). Primary: look the model number up in
# screensizes.csv (field 6 of .kobo/version, leading 0s/dashes stripped -- the same
# field Plato uses). Fallback: FBInk's reported geometry. Size drives every position
# and font size below, so the same script fits different Kobo panels.
MODEL=$(cut -f6 -d',' /mnt/onboard/.kobo/version 2>/dev/null | sed 's/^[0-]*//')
ROW=$(grep "^${MODEL}|" "$SIZES" 2>/dev/null)
if [ -n "$ROW" ]; then
    W=$(echo "$ROW" | cut -d'|' -f2)
    H=$(echo "$ROW" | cut -d'|' -f3)
else
    eval "$(${FBINK} -e 2>/dev/null)"
    W=${viewWidth:-1024}
    H=${viewHeight:-758}
fi
echo "model=${MODEL:-?} screen=${W}x${H}"

# Derive layout from the resolved size. The constants reproduce the original Kobo
# Glo (1024x758) values exactly and scale proportionally on other panels.
LMARGIN=$((W * 5 / 100))
RMARGIN=$((W * 5 / 100))
SPLASH_TOP=$((H * 40 / 100))
# Attribution sits in a band at the bottom; weather is the SAME-height band
# mirrored to the top. A band must be at least as tall as its glyphs or fbink
# fits nothing and draws blank -- a too-thin top strip is why weather used to
# vanish while the (taller) attribution band rendered fine.
AT_TOP=$((H - H * 8 / 100));  AT_BOT=$((H * 15 / 1000))     # attribution: band at bottom
WX_TOP="$AT_BOT";             WX_BOT="$AT_TOP"              # weather: same band, at top
# scale() maps a Glo-tuned pixel value (size/offset) onto this panel's height.
scale() { echo $(( $1 * H / 758 )); }

# Splash (margins-only positioning, no -M).
"$FBINK" -q -c -m -t regular="$REG",italic="$ITAL",size=$(scale 28),top="$SPLASH_TOP",left="$LMARGIN",right="$RMARGIN",padding=BOTH,format "*Literary Clock*"
sleep 2

# Main loop (runs until the device is rebooted).
COUNTER=0
while true; do
    TIME=$(date +%H:%M)

    # Weather: refresh hourly when online; the cache is the source of truth, so a
    # failed ping never throws away a still-valid reading. Empty until first success.
    if [ "$WEATHER_ENABLED" = 1 ] && [ $((COUNTER % 60)) -eq 0 ]; then
        if ping -c 1 -W 2 wttr.in > /dev/null 2>&1; then
            FRESH=$(wget -q -T 5 -O - "wttr.in/$CITY?format=%l:+%C,+%t" 2>/dev/null)
            [ -n "$FRESH" ] && echo "$FRESH" > "$WEATHER_CACHE"
        fi
    fi
    WEATHER=
    [ "$WEATHER_ENABLED" = 1 ] && WEATHER=$(cat "$WEATHER_CACHE" 2>/dev/null)

    # Pick one random matching quote for this minute.
    LINE=$(grep "^$TIME|" "$CSV" | awk -v s="$(date +%s)" 'BEGIN{srand(s)}{a[NR]=$0}END{if(NR)print a[int(rand()*NR)+1]}')
    if [ -z "$LINE" ]; then
        DISPLAY_TEXT="Time passes.  ***$TIME***"
        ATTRIB=
    else
        QUOTE=$(echo "$LINE" | cut -d'|' -f3)
        HIGHLIGHT=$(echo "$LINE" | cut -d'|' -f2)
        BOOK=$(echo "$LINE" | cut -d'|' -f4 | sed 's/^ *//;s/ *$//')
        AUTHOR=$(echo "$LINE" | cut -d'|' -f5 | sed 's/^ *//;s/ *$//')
        ESCAPED=$(echo "$HIGHLIGHT" | sed 's/[.[\*^$()+?{}|]/\\&/g')
        DISPLAY_TEXT=$(echo "$QUOTE" | sed "s|$ESCAPED|***$HIGHLIGHT***|")
        ATTRIB="— $BOOK, $AUTHOR"
    fi

    # Adaptive font size by quote length, with a matching char budget so the text
    # provably fits. SZ scales with screen height, BUDGET with screen area (the
    # W/1024 and H/758 factors are applied separately to avoid 32-bit overflow).
    # Over-budget quotes are truncated with an ellipsis.
    LEN=$(printf '%s' "$DISPLAY_TEXT" | wc -c)
    if [ "$LEN" -gt 420 ]; then SZ=16; BUDGET=900
    elif [ "$LEN" -gt 250 ]; then SZ=20; BUDGET=620
    elif [ "$LEN" -gt 100 ]; then SZ=24; BUDGET=420
    else SZ=28; BUDGET=200
    fi
    BUDGET=$(( BUDGET * W / 1024 * H / 758 ))
    SZ=$(scale "$SZ")
    if [ "$LEN" -gt "$BUDGET" ]; then
        DISPLAY_TEXT=$(printf '%s' "$DISPLAY_TEXT" | cut -c1-"$BUDGET")
        DISPLAY_TEXT="$DISPLAY_TEXT…"
    fi

    # Periodic full flash to clear eInk ghosting.
    COUNTER=$((COUNTER + 1))
    if [ "$COUNTER" -ge 5 ]; then
        "$FBINK" -q -f -k
        COUNTER=0
    fi

    # Draw order matters. Clear, then the quote centered both ways with -m -M
    # (a full-screen refresh) FIRST, then weather/attribution in thin BOUNDED strips
    # (top= AND bottom= set) so they can't wipe the centered quote. -M must NOT be
    # combined with top=/bottom= (that blanks the screen), so the quote uses
    # left/right margins only.
    "$FBINK" -q -c
    "$FBINK" -q -m -M -t regular="$REG",bold="$BOLD",italic="$ITAL",bolditalic="$BOLDITAL",size="$SZ",left="$LMARGIN",right="$RMARGIN",padding=BOTH,format "$DISPLAY_TEXT"
    RC=$?
    echo "quote fbink rc=$RC sz=$SZ len=$LEN time=$TIME"
    if [ "$RC" -ne 0 ]; then
        # Fallback: bounded top-aligned box (no -M) so something always shows.
        "$FBINK" -q -m -t regular="$REG",size=$(scale 20),top=$(scale 90),bottom=$(scale 80),left="$LMARGIN",right="$RMARGIN",padding=BOTH "$DISPLAY_TEXT"
        echo "quote fallback rc=$?"
    fi
    sleep 1   # let the centered quote settle before the strips refresh

    # Weather strip: BOUNDED band at the very top, same height as the attribution
    # band below (a thinner band is too short for the glyphs and draws nothing).
    if [ -n "$WEATHER" ]; then
        "$FBINK" -q -m -t regular="$REG",size=$(scale 14),top="$WX_TOP",bottom="$WX_BOT",left="$LMARGIN",right="$RMARGIN",padding=BOTH "$WEATHER"
        echo "weather fbink rc=$? text=$WEATHER"
    fi

    # Attribution: smaller italic, thin BOUNDED box at the very bottom. top= MUST be
    # set too; with bottom= alone fbink makes a full-height box, top-aligns the text
    # and refreshes the whole screen -- which wipes the quote.
    [ -n "$ATTRIB" ] && "$FBINK" -q -m -t italic="$ITAL",size=$(scale 14),top="$AT_TOP",bottom="$AT_BOT",left="$LMARGIN",right="$RMARGIN",padding=BOTH "$ATTRIB"

    # Sleep to the top of the next minute.
    REM=$(( 60 - $(date +%S) ))
    sleep "$REM"
done
