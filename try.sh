#!/bin/sh
# Installs RUNOME from a folder with archives in a new system, starts its programs and removes them again.
set -eu
archives=$1
installer=$(dirname "$0")/get-runome.sh
kind=glibc
! ls /lib/ld-musl-* >/dev/null 2>&1 || kind=musl
archive=$(ls "$archives"/runome-*-"$(uname -m)-$kind.tar.gz")

# Prints the login screen that the next start shows.
login_screen() {
    basename "$(readlink "$screen_link")" .service
}

# Stops the test when the next login screen is not the expected one.
expect_screen() {
    if [ "$(login_screen)" != "$1" ]; then
        echo "the login screen is $(login_screen) instead of $1 $2" >&2
        exit 1
    fi
}

# Stops the test when the file of Debian names another program than the expected one.
expect_program() {
    if [ -e "$screen_program" ] && ! grep -qx "$1" "$screen_program"; then
        echo "$screen_program names $(cat "$screen_program") instead of $1" >&2
        exit 1
    fi
}

# Adds systemd where the image of a distro leaves it out, which every real computer with it has.
add_systemd() {
    if command -v apt-get; then
        apt-get update -q
        DEBIAN_FRONTEND=noninteractive apt-get install -qy --no-install-recommends systemd
        mkdir -p /etc/X11
        echo /usr/sbin/olddm >"$screen_program"
    elif command -v dnf; then
        dnf install -qy systemd
    elif command -v zypper; then
        zypper -q --non-interactive install --no-recommends systemd
    fi
}

screen_link=/etc/systemd/system/display-manager.service
screen_program=/etc/X11/default-display-manager
units=/usr/lib/systemd/system
has_systemd=no
add_systemd >/dev/null
if command -v systemctl >/dev/null && [ -d "$units" ]; then
    has_systemd=yes
    # Stands in for the login screen of a distro, which has its link already.
    printf '[Service]\nExecStart=/bin/true\n[Install]\nAlias=display-manager.service\n' >"$units/olddm.service"
    ln -sf "$units/olddm.service" "$screen_link"
fi

sh "$installer" --archive "$archive"
while read -r file; do
    [ -e "$file" ] || { echo "$file was not installed" >&2; exit 1; }
done </usr/share/runome/files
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

if [ "$has_systemd" = yes ]; then
    echo "== login screens"
    expect_screen rdm "after the installation"
    expect_program /usr/bin/rdm
    systemctl enable --force olddm
    expect_screen olddm "after a change by hand"
    sh "$installer" --archive "$archive" >/dev/null
    expect_screen olddm "after an update that has to keep the choice"
    expect_program /usr/sbin/olddm
    systemctl enable --force rdm
    expect_screen rdm "after a change back by hand"
fi

echo "== again, as an update"
sh "$installer" --archive "$archive"

echo "== remove"
sh "$installer" --remove
if [ -e /usr/bin/runome-shell ] || [ -e /usr/share/runome ]; then
    echo "some files are still there" >&2
    exit 1
fi
if [ "$has_systemd" = yes ]; then
    expect_screen olddm "after the removal"
    expect_program /usr/sbin/olddm
fi
echo "RUNOME works here"
