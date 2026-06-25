#!/bin/sh
# Build litclock-kobo.zip whose ROOT is the Kobo onboard overlay, so it unzips
# straight onto /mnt/onboard. Run from the repo root. Needs `zip`.
set -e
OUT=litclock-kobo.zip
rm -f "$OUT"
zip -X -r "$OUT" \
    litclock.png \
    .adds/litclock/litclock.sh \
    .adds/litclock/litclock-smoke.sh \
    .adds/litclock/quotes.csv \
    .adds/litclock/litclock.conf \
    .adds/litclock/screensizes.csv \
    .adds/kfmon/config/litclock.ini
echo "built $OUT"