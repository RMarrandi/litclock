#!/bin/sh
export PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/bin
[ "$1" = _go ] || { tr -d '\r' < "$0" > /tmp/litclock-smoke-run.sh 2>/dev/null && exec /bin/sh /tmp/litclock-smoke-run.sh _go ; exit 2 ; }
# Stage-0 smoke test: prove KFMon -> sh -> fbink -> log works. Does NOT touch Nickel,
# so there is no takeover and no reboot risk. Success = a "smoke test ran" line in the
# log AND "litclock works" flashes on screen. fbink -t needs a font path or it fails
# rc 255 and draws nothing. To use it, point litclock.ini's action= here temporarily.
LITDIR=/mnt/onboard/.adds/litclock
KOREADER=/mnt/onboard/.adds/koreader
REG="$KOREADER/fonts/noto/NotoSerif-Regular.ttf"
echo "smoke test ran at $(date)" >> "$LITDIR/litclock.log" 2>&1
"$KOREADER/fbink" -q -c -m -t regular="$REG",size=40 "litclock works"
echo "smoke fbink rc=$?" >> "$LITDIR/litclock.log" 2>&1
sleep 4
