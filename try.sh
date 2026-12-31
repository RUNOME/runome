#!/bin/sh
# Installs RUNOME from a folder with archives in a new system, starts its programs and removes them again.
set -eu
archives=$1
installer=$(dirname "$0")/get-runome.sh
kind=glibc
! ls /lib/ld-musl-* >/dev/null 2>&1 || kind=musl
archive=$(ls "$archives"/runome-*-"$(uname -m)-$kind.tar.gz")

sh "$installer" --archive "$archive"
for program in rdm runome-session runome-settings-daemon runome-shell runome-control-center rnautilus runome-console \
    runome-text-editor; do
    "$program" --help >/dev/null || { echo "$program does not start" >&2; exit 1; }
done
id rdm >/dev/null
# A login follows the rules for text consoles, which a small system may lack.
if [ ! -e /etc/pam.d/login ] && [ ! -e /usr/lib/pam.d/login ]; then
    echo "there are no login rules" >&2
    exit 1
fi

echo "== again, as an update"
sh "$installer" --archive "$archive"

echo "== remove"
sh "$installer" --remove
if [ -e /usr/bin/runome-shell ] || [ -e /usr/share/runome ]; then
    echo "some files are still there" >&2
    exit 1
fi
echo "RUNOME works here"
