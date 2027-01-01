#!/bin/sh
# Installs, updates or removes the whole RUNOME desktop.
set -eu

RELEASES=https://github.com/RUNOME/runome/releases
OLDEST_GLIBC=2.35
SHARE=/usr/share/runome
# Systems with a read-only /usr get RUNOME as an extension, which systemd lays over /usr at every start.
EXTENSION=/var/lib/extensions/runome
NEXT_EXTENSION=/var/lib/runome/next
OLD_EXTENSION=/var/lib/runome/old
# This file is there while SELinux guards the system.
SELINUX=/sys/fs/selinux/enforce
SCREEN_LINK=/etc/systemd/system/display-manager.service
RDM_UNIT=/usr/lib/systemd/system/rdm.service
RDM_PROGRAM=/usr/bin/rdm
# Names the login screen that was here before RUNOME, which comes back when RUNOME is removed.
REPLACED_SCREEN=/var/lib/rdm/replaced
# Debian names the program of the login screen here, and its updates turn that one on again.
SCREEN_PROGRAM=/etc/X11/default-display-manager
REPLACED_PROGRAM=/var/lib/rdm/replaced-program
# NixOS takes programs only from its configuration, so it gets a module for that.
NIXOS_MODULE=/etc/nixos/runome.nix
SCREEN_IS_NEXT="The login screen of RUNOME shows up after the next start of the computer."
HELP="Installs or updates the RUNOME desktop.

Usage: get-runome.sh [options]

  --keep-login-screen  Keep the login screen that is there, where RUNOME shows up as a choice
  --login-screen       Use the login screen of RUNOME again after another one was chosen
  --version VERSION    Install this version instead of the newest one, such as 0.1.0
  --archive FILE       Install a release archive from this computer, without a download
  --remove             Remove RUNOME again
  --help               Show this text"

say() {
    printf '%s\n' "$*"
}

fail() {
    printf 'RUNOME: %s\n' "$*" >&2
    exit 1
}

has() {
    command -v "$1" >/dev/null 2>&1
}

as_root() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
    elif has sudo; then
        sudo "$@"
    elif has doas; then
        doas "$@"
    else
        fail "this needs the rights of root, and neither sudo nor doas is here. Run it as root."
    fi
}

processor() {
    case $(uname -m) in
    x86_64 | amd64) echo x86_64 ;;
    aarch64 | arm64) echo aarch64 ;;
    *) fail "there is no build for the processor $(uname -m), only for x86_64 and aarch64." ;;
    esac
}

is_older() {
    [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" = "$1" ]
}

# Tells which of the two builds fits the C library of this system.
library_kind() {
    glibc=$(getconf GNU_LIBC_VERSION 2>/dev/null | cut -d ' ' -f 2) || glibc=
    if [ -n "$glibc" ]; then
        if is_older "$glibc" "$OLDEST_GLIBC"; then
            fail "this system has glibc $glibc, and RUNOME needs $OLDEST_GLIBC or newer. A newer release of the distro has it."
        fi
        echo glibc
    elif ls /lib/ld-musl-* >/dev/null 2>&1; then
        echo musl
    else
        fail "the C library of this system is not known."
    fi
}

check_system() {
    [ "$(uname -s)" = Linux ] || fail "this works only on Linux."
    if [ ! -e /run/ostree-booted ] &&
        as_root sh -c "mkdir -p $SHARE && touch $SHARE/.check && rm $SHARE/.check && { rmdir $SHARE || :; }" 2>/dev/null; then
        return
    fi
    if [ ! -d /run/systemd/system ] || ! has systemd-sysext; then
        fail "the system folder /usr cannot be changed here, and systemd-sysext, which could add to it, is missing."
    fi
    say "The system folder /usr is read-only here, so RUNOME becomes a system extension."
    base=$NEXT_EXTENSION
}

download() {
    if has curl; then
        curl --proto '=https' --tlsv1.2 -fsSL --retry 3 -o "$2" "$1"
    elif has wget; then
        wget -q -O "$2" "$1"
    else
        fail "neither curl nor wget is here."
    fi
}

find_release() {
    if [ -n "$version" ]; then
        place=$RELEASES/download/v$version
    else
        place=$RELEASES/latest/download
    fi
    say "Downloading RUNOME ..."
    download "$place/SHA256SUMS" "$work/SHA256SUMS" || fail "the release was not found at $place"
}

# Gets a file of the release and checks that it arrived as it was published.
get_file() {
    download "$place/$1" "$work/$1" || fail "the download of $1 failed."
    grep -F "  $1" "$work/SHA256SUMS" >"$work/expected"
    (cd "$work" && sha256sum -c expected >/dev/null) || fail "$1 is damaged, so nothing was installed. Try again."
}

get_archive() {
    find_release
    name=$(sed -n "s/^[0-9a-f]*  \(runome-.*-$cpu-$kind\.tar\.gz\)\$/\1/p" "$work/SHA256SUMS")
    [ -n "$name" ] || fail "this release has no build for $cpu with $kind."
    get_file "$name"
    archive=$work/$name
}

# Prints the files of the configuration that use the module.
users_of_module() {
    grep -rlF --include='*.nix' "$(basename "$NIXOS_MODULE")" "$(dirname "$NIXOS_MODULE")" 2>/dev/null || true
}

add_to_nixos() {
    [ -z "$archive" ] || fail "NixOS gets RUNOME from its configuration, so --archive does not work here."
    find_release
    grep -qF "  $(basename "$NIXOS_MODULE")" "$work/SHA256SUMS" || fail "this release has nothing for NixOS."
    get_file "$(basename "$NIXOS_MODULE")"
    as_root install -m 644 "$work/$(basename "$NIXOS_MODULE")" "$NIXOS_MODULE"
    if [ -n "$(users_of_module)" ]; then
        say "The new version is in $NIXOS_MODULE. 'sudo nixos-rebuild switch' installs it."
        return
    fi
    say "RUNOME is ready in $NIXOS_MODULE. Two steps are left, because NixOS follows its configuration:"
    say "1. Add ./$(basename "$NIXOS_MODULE") to the imports in $(dirname "$NIXOS_MODULE")/configuration.nix"
    if [ "$wants_login_screen" != no ]; then
        say "   and this line to the file, for the login screen:  services.runome.loginScreen = true;"
    fi
    say "2. Run 'sudo nixos-rebuild switch' and restart the computer."
}

remove_from_nixos() {
    [ -e "$NIXOS_MODULE" ] || fail "RUNOME is not in $(dirname "$NIXOS_MODULE")."
    users=$(users_of_module)
    if [ -n "$users" ]; then
        fail "take the lines with runome out of these files first, then run this again:
$users"
    fi
    as_root rm "$NIXOS_MODULE"
    say "The module is gone. 'sudo nixos-rebuild switch' removes the programs."
}

# Installs packages, and those that fail one by one so that the others still arrive.
install_useful() {
    say "Installing packages for sound, thumbnails and other extras, which can take a few minutes ..."
    # The names never hold spaces, so they are split here on purpose.
    # shellcheck disable=SC2086
    if ! "$@" $useful >"$work/packages.log" 2>&1; then
        for package in $useful; do
            "$@" "$package" >"$work/packages.log" 2>&1 || skipped="$skipped $package"
        done
    fi
}

install_packages() {
    say "Installing the packages RUNOME needs ..."
    skipped=
    # shellcheck disable=SC2086
    if has pacman; then
        needed="libinput libxkbcommon seatd mesa wayland pam libpipewire xkeyboard-config dbus polkit adwaita-fonts tzdata"
        useful="xorg-xwayland pipewire wireplumber pipewire-pulse xdg-desktop-portal-gtk gsettings-desktop-schemas dconf
            adwaita-icon-theme noto-fonts sound-theme-freedesktop upower bluez gvfs hunspell-en_us hwdata
            curl gnome-online-accounts-gtk"
        # New package lists without an update of the system would mix old and new libraries, so they are only the second try.
        as_root pacman -S --needed --noconfirm $needed || as_root pacman -Sy --needed --noconfirm $needed || return 1
        install_useful as_root pacman -S --needed --noconfirm
    elif has apt-get; then
        needed="libinput10 libxkbcommon0 libseat1 libgbm1 libegl1 libgles2 libgl1-mesa-dri libudev1 libpam0g
            libwayland-server0 libpipewire-0.3-0 xkb-data dbus-user-session libpam-systemd polkitd fonts-inter fonts-noto-mono tzdata"
        useful="xwayland pipewire wireplumber pipewire-pulse xdg-desktop-portal-gtk gsettings-desktop-schemas dconf-cli
            libglib2.0-bin adwaita-icon-theme fonts-noto-core sound-theme-freedesktop upower bluez gvfs-backends
            hunspell-en-us pkexec curl gnome-online-accounts-gtk"
        as_root apt-get update -q >"$work/packages.log" 2>&1 || return 1
        as_root env DEBIAN_FRONTEND=noninteractive apt-get install -qy --no-install-recommends $needed || return 1
        install_useful as_root env DEBIAN_FRONTEND=noninteractive apt-get install -qy --no-install-recommends
    elif has dnf; then
        needed="libinput libxkbcommon libseat mesa-libgbm mesa-libEGL mesa-libGLES mesa-dri-drivers systemd-libs
            libwayland-server systemd-pam pam pipewire-libs xkeyboard-config dbus-daemon polkit adwaita-sans-fonts adwaita-mono-fonts tzdata"
        useful="xorg-x11-server-Xwayland pipewire wireplumber pipewire-pulseaudio xdg-desktop-portal-gtk
            gsettings-desktop-schemas dconf glib2 adwaita-icon-theme google-noto-sans-fonts sound-theme-freedesktop
            upower bluez gvfs hunspell-en-US hwdata curl gnome-online-accounts-gtk"
        as_root dnf install -qy --setopt=install_weak_deps=False $needed || return 1
        install_useful as_root dnf install -qy --setopt=install_weak_deps=False
    elif has zypper; then
        needed="libinput10 libxkbcommon0 libseat1 libgbm1 Mesa-libEGL1 Mesa-libGLESv2-2 Mesa-dri libudev1 pam
            libwayland-server0 libpipewire-0_3-0 xkeyboard-config dbus-1 systemd polkit adwaita-fonts timezone"
        useful="xwayland pipewire wireplumber pipewire-pulseaudio xdg-desktop-portal-gtk gsettings-desktop-schemas
            dconf glib2-tools adwaita-icon-theme google-noto-sans-fonts sound-theme-freedesktop upower bluez gvfs
            myspell-en_US hwdata curl"
        as_root zypper -q --non-interactive install --no-recommends $needed || return 1
        install_useful as_root zypper -q --non-interactive install --no-recommends
    elif has apk; then
        needed="libinput-libs libxkbcommon libseat mesa-gbm mesa-egl mesa-gles mesa-dri-gallium linux-pam
            wayland-libs-server util-linux-login pipewire-libs libgcc xkeyboard-config dbus elogind polkit-elogind adwaita-fonts tzdata"
        useful="xwayland pipewire wireplumber pipewire-pulse xdg-desktop-portal-gtk gsettings-desktop-schemas dconf glib
            adwaita-icon-theme font-noto sound-theme-freedesktop upower bluez gvfs hunspell-en hwdata-pci curl"
        as_root apk add -q $needed || return 1
        install_useful as_root apk add -q
    elif has xbps-install; then
        needed="libinput libxkbcommon libseat libgbm libEGL libGLES mesa-dri eudev-libudev pam libpipewire libgcc
            wayland xkeyboard-config dbus elogind polkit adwaita-fonts tzdata"
        useful="xorg-server-xwayland pipewire wireplumber xdg-desktop-portal-gtk gsettings-desktop-schemas dconf glib
            adwaita-icon-theme noto-fonts-ttf sound-theme-freedesktop upower bluez gvfs hunspell-en_US hwids curl"
        as_root xbps-install -Sy $needed || return 1
        install_useful as_root xbps-install -y
    else
        say "The package manager of this distro is not known, so only the programs are installed."
    fi
    if [ -n "$skipped" ]; then
        say "These packages are not here, and what they do is missing in RUNOME:$skipped"
    fi
}

# Lets the system know about changed files, with every tool that is here.
refresh_system() {
    if [ -n "$base" ]; then
        as_root systemctl daemon-reload
        return
    fi
    if has glib-compile-schemas; then
        # It warns about old names in the schemas of other programs, which says nothing about RUNOME.
        as_root glib-compile-schemas /usr/share/glib-2.0/schemas 2>"$work/schemas.log" || cat "$work/schemas.log" >&2
    fi
    if has update-desktop-database; then
        as_root update-desktop-database -q /usr/share/applications
    fi
    if has gtk-update-icon-cache; then
        as_root gtk-update-icon-cache -qf /usr/share/icons/hicolor
    fi
    if [ -d /run/systemd/system ]; then
        as_root systemctl daemon-reload
    fi
}

# Removes the files in the first list that are not in the second one.
remove_files() {
    sort "$1" >"$work/old"
    sort "$2" >"$work/new"
    comm -23 "$work/old" "$work/new" | while read -r file; do
        case $file in
        /usr/*) [ -n "$base" ] || as_root rm -f "$file" ;;
        /etc/pam.d/* | /etc/init.d/rdm | /etc/sv/rdm/run | /etc/systemd/system/rdm*.service) as_root rm -f "$file" ;;
        esac
    done
}

# Copies a file of RUNOME to /etc and lists it, so it goes away with RUNOME.
install_file() {
    as_root mkdir -p "$(dirname "$2")"
    as_root cp "$base$1" "$2"
    grep -qxF "$2" "$base$SHARE/files" || echo "$2" | as_root tee -a "$base$SHARE/files" >/dev/null
}

# Adds the library that opens the screen, which a read-only system may lack and cannot install.
add_seat_library() {
    for folder in /usr/lib64 /usr/lib; do
        if [ -d "$folder" ] && [ ! -L "$folder" ]; then
            break
        fi
    done
    library=$folder/libseat.so.1
    if [ ! -e "$library" ] || [ -e "$EXTENSION$library" ]; then
        as_root mkdir -p "$base$folder"
        as_root cp "$base/usr/lib/runome/libseat.so.1" "$base$library"
    fi
}

# Moves the finished extension to its place, so that a failure before leaves the old one alone.
activate_extension() {
    add_seat_library
    # The login screen starts before systemd knows the units of extensions, so its unit is in /etc.
    install_file "$RDM_UNIT" /etc/systemd/system/rdm.service
    install_file /usr/lib/systemd/system/rdm-failed.service /etc/systemd/system/rdm-failed.service
    as_root mkdir -p "$base/usr/lib/extension-release.d" "$(dirname "$EXTENSION")"
    echo "ID=_any" | as_root tee "$base/usr/lib/extension-release.d/extension-release.runome" >/dev/null
    labels=/etc/selinux/targeted/contexts/files/file_contexts
    if [ -e "$SELINUX" ] && [ -f "$labels" ]; then
        as_root setfiles -F -r "$base" "$labels" "$base"
        # Own rules would keep the system image from updating its rules, so these two labels are set by hand.
        as_root chcon -t xdm_exec_t "$base/usr/bin/rdm"
        as_root chcon -t bin_t "$base/usr/lib/rdm/rdm-session"
    fi
    as_root rm -rf "$OLD_EXTENSION"
    [ ! -d "$EXTENSION" ] || as_root mv "$EXTENSION" "$OLD_EXTENSION"
    as_root mv "$base" "$EXTENSION"
    as_root systemctl enable -q systemd-sysext.service
    as_root systemd-sysext refresh
    as_root rm -rf "$OLD_EXTENSION"
}

# Adds the login rules where this system looks for them.
install_login_rules() {
    for library in /lib/libpam.so.0 /usr/lib/libpam.so.0 /lib64/libpam.so.0 /usr/lib64/libpam.so.0 \
        /lib/*-linux-gnu/libpam.so.0 /usr/lib/*-linux-gnu/libpam.so.0; do
        if [ -e "$library" ] && grep -q /usr/lib/pam.d "$library"; then
            return
        fi
    done
    sed -n 's,^/usr/lib/pam.d/,,p' "$base$SHARE/files" >"$work/rules"
    while read -r rules; do
        install_file "/usr/lib/pam.d/$rules" "/etc/pam.d/$rules"
    done <"$work/rules"
}

add_login_account() {
    if has systemd-sysusers; then
        as_root systemd-sysusers rdm.conf
    elif ! id rdm >/dev/null 2>&1; then
        if has useradd; then
            as_root useradd --system --user-group --home-dir /var/lib/rdm/greeter --shell /sbin/nologin rdm
        else
            as_root addgroup -S rdm
            as_root adduser -S -D -H -h /var/lib/rdm/greeter -s /sbin/nologin -G rdm rdm
        fi
    fi
    as_root mkdir -p /var/lib/rdm/greeter
    as_root chmod 711 /var/lib/rdm
    as_root chown rdm:rdm /var/lib/rdm/greeter
    as_root chmod 700 /var/lib/rdm/greeter
}

# Lets SELinux know the login screen, which it would stop from starting a session otherwise.
label_login_screen() {
    [ -e "$SELINUX" ] || return 0
    if [ -n "$base" ]; then
        as_root chcon -R -t xdm_var_lib_t /var/lib/rdm
        return
    fi
    if ! as_root semodule -i /usr/share/rdm/rdm.cil || ! as_root restorecon -RF /usr/bin/rdm /usr/lib/rdm /var/lib/rdm; then
        say "SELinux did not take the rules of the login screen, so it may refuse to log you in."
    fi
}

choose_with_openrc() {
    others=
    for screen in gdm sddm lightdm lxdm greetd ly display-manager; do
        [ ! -e "/etc/runlevels/default/$screen" ] || others="$others $screen"
    done
    if [ -n "$others" ] && keeps_login_screen; then
        echo "${others##* }" | as_root tee "$REPLACED_SCREEN" >/dev/null
        say "Your login screen (${others# }) stays. Choose RUNOME there when you log in."
        say "To use the one of RUNOME, run this again with --login-screen."
        return
    fi
    for screen in $others; do
        as_root rc-update del "$screen" default
        echo "$screen" | as_root tee "$REPLACED_SCREEN" >/dev/null
    done
    if [ ! -e /etc/runlevels/sysinit/udev ] && has setup-devd; then
        say "Turning on udev, which finds screens, keyboards and mice."
        as_root setup-devd udev >"$work/devices.log" 2>&1 || tail -n 5 "$work/devices.log" >&2
    fi
    install_file /usr/share/rdm/openrc /etc/init.d/rdm
    for service in dbus elogind rdm; do
        as_root rc-update add "$service" default
    done
    say "$SCREEN_IS_NEXT"
}

choose_with_runit() {
    services=/var/service
    begins="The login screen of RUNOME starts in a moment."
    # The running services have no folder in a system that is not started, such as a container.
    if [ ! -d "$services" ]; then
        services=/etc/runit/runsvdir/default
        begins=$SCREEN_IS_NEXT
    fi
    others=
    for screen in gdm sddm lightdm lxdm greetd ly; do
        [ ! -L "$services/$screen" ] || others="$others $screen"
    done
    install_file /usr/share/rdm/runit /etc/sv/rdm/run
    # A change of the login screen works at once here, which would end the session of the user.
    if [ -n "$others" ]; then
        say "Your login screen (${others# }) stays. Choose RUNOME there when you log in."
        say "To use the one of RUNOME, log in on a text console and run this as root:"
        for screen in $others; do
            say "  rm $services/$screen"
        done
        say "  ln -s /etc/sv/rdm $services/"
        return
    fi
    say "$begins"
    for service in dbus elogind rdm; do
        [ -L "$services/$service" ] || as_root ln -s "/etc/sv/$service" "$services/"
    done
}

# Tells whether the login screen that is there stays, because the user wants it or went back to it after a change.
keeps_login_screen() {
    [ "$wants_login_screen" = no ] || { [ -z "$wants_login_screen" ] && [ -e "$REPLACED_SCREEN" ]; }
}

# Prints the commands that turn on a login screen, which are not the same for all of them.
say_how_to_use() {
    unit=$1
    program=$2
    [ ! -e "$SCREEN_PROGRAM" ] || say "  echo $program | sudo tee $SCREEN_PROGRAM"
    if grep -q '^Alias=display-manager.service' "$unit"; then
        say "  sudo systemctl enable --force $(basename "$unit" .service)"
    else
        say "  sudo ln -sf $unit $SCREEN_LINK"
    fi
}

# Names a program in the file of Debian, and remembers the one that was there before RUNOME.
name_screen_program() {
    [ -e "$SCREEN_PROGRAM" ] || return 0
    if [ "$(cat "$SCREEN_PROGRAM")" != "$RDM_PROGRAM" ]; then
        as_root cp "$SCREEN_PROGRAM" "$REPLACED_PROGRAM"
    fi
    echo "$1" | as_root tee "$SCREEN_PROGRAM" >/dev/null
}

# Uses the login screen of RUNOME, unless the user wants to keep another one.
choose_login_screen() {
    if [ -d /run/openrc ]; then
        choose_with_openrc
        return
    elif [ -d /etc/sv ] && has sv; then
        choose_with_runit
        return
    elif ! has systemctl; then
        say "Start a session with 'runome-session' after a login on a text console."
        return
    fi
    link=$(readlink "$SCREEN_LINK" || true)
    used=$(basename "${link:-none}" .service)
    if [ "$used" = rdm ]; then
        name_screen_program "$RDM_PROGRAM"
        say "The login screen of RUNOME is turned on."
        return
    fi
    is_kept=no
    ! keeps_login_screen || is_kept=yes
    if [ -n "$link" ]; then
        echo "$link" | as_root tee "$REPLACED_SCREEN" >/dev/null
        if [ "$is_kept" = yes ]; then
            # Somebody who went back with systemctl alone still has the name of RUNOME in the file of Debian.
            [ ! -e "$REPLACED_PROGRAM" ] || name_screen_program "$(cat "$REPLACED_PROGRAM")"
            say "Your login screen ($used) stays. Choose RUNOME there when you log in."
            say "To use the one of RUNOME from the next start on, run:"
            say_how_to_use "$RDM_UNIT" "$RDM_PROGRAM"
            return
        fi
    fi
    name_screen_program "$RDM_PROGRAM"
    as_root systemctl enable --force rdm.service
    as_root systemctl set-default graphical.target
    say "$SCREEN_IS_NEXT"
    if [ -n "$link" ] && [ -e "$link" ]; then
        say "To go back to your old one ($used), run:"
        say_how_to_use "$link" "$(cat "$REPLACED_PROGRAM" 2>/dev/null || true)"
    fi
}

# Names the libraries that a program looks for and that this system does not have.
check_programs() {
    missing=$(for program in rdm runome-session runome-shell rnautilus; do
        ldd "/usr/bin/$program" 2>&1 | sed -n 's/^[[:space:]]*\([^ ]*\) => not found.*/\1/p'
    done | sort -u | tr '\n' ' ')
    # The desktop loads these while it runs, so they are not in the list of its file.
    for library in libwayland-server.so.0 libEGL.so.1; do
        [ -n "$(find /lib/ /lib64/ /usr/lib/ /usr/lib64/ -maxdepth 2 -name "$library" 2>/dev/null)" ] ||
            missing="$missing$library "
    done
    [ -z "$missing" ] || fail "RUNOME is installed, but these libraries are missing: $missing"
}

install_runome() {
    check_system
    cpu=$(processor)
    kind=$(library_kind)
    [ -n "$archive" ] || get_archive
    if [ -z "$base" ] && ! install_packages; then
        [ ! -s "$work/packages.log" ] || tail -n 5 "$work/packages.log" >&2
        fail "the packages could not be installed. The lines above say why."
    fi
    tar -xzOf "$archive" .$SHARE/files >"$work/files" || fail "$archive is not a release of RUNOME."
    [ ! -f "$SHARE/files" ] || remove_files "$SHARE/files" "$work/files"
    say "Installing RUNOME ..."
    # The shell with the rights of root reads this text, so nothing in it is filled in here.
    # shellcheck disable=SC2016
    as_root sh -c 'umask 022; rm -rf "$3"; mkdir -p "$2"; tar -C "$2" -xzf "$1"' sh "$archive" "$base/" "$NEXT_EXTENSION"
    install_login_rules
    [ -z "$base" ] || activate_extension
    add_login_account
    label_login_screen
    refresh_system
    check_programs
    say "RUNOME $(cat "$SHARE/version") is installed."
    choose_login_screen
    if [ -d /run/systemd/system ] && ! systemctl is-active -q NetworkManager; then
        say "The network page of the settings needs NetworkManager, which is not running here."
    fi
}

# Finds another login screen for somebody who turned on the one of RUNOME by hand.
find_other_login_screen() {
    for screen in gdm gdm3 sddm plasmalogin lightdm lxdm; do
        for folder in /usr/lib/systemd/system /lib/systemd/system; do
            if [ -e "$folder/$screen.service" ]; then
                echo "$folder/$screen.service"
                return
            fi
        done
    done
}

# Turns the login screen of RUNOME off and the one that was there before on again.
restore_login_screen() {
    before=$(as_root cat "$REPLACED_SCREEN" 2>/dev/null) || before=
    used=$(readlink "$SCREEN_LINK" || true)
    if [ "$(basename "${used:-none}")" = rdm.service ]; then
        as_root systemctl disable rdm.service
        [ -n "$before" ] || before=$(find_other_login_screen)
        if [ -e "$before" ]; then
            as_root ln -s "$before" "$SCREEN_LINK"
            [ ! -e "$REPLACED_PROGRAM" ] || as_root cp "$REPLACED_PROGRAM" "$SCREEN_PROGRAM"
        else
            before=
        fi
    elif has rc-update && [ -e /etc/runlevels/default/rdm ]; then
        as_root rc-update del rdm default
        [ -z "$before" ] || as_root rc-update add "$before" default || before=
    else
        as_root rm -f "$REPLACED_SCREEN" "$REPLACED_PROGRAM"
        return 0
    fi
    as_root rm -f "$REPLACED_SCREEN" "$REPLACED_PROGRAM"
    if [ -n "$before" ]; then
        say "The login screen $(basename "$before" .service) is back from the next start on."
    else
        say "There is no login screen from the next start on. Turn another one on, such as with 'systemctl enable gdm'."
    fi
}

remove_runome() {
    [ -f "$SHARE/files" ] || fail "RUNOME is not installed here, or not with this script."
    [ ! -d "$EXTENSION" ] || base=$EXTENSION
    restore_login_screen
    if [ -e "$SELINUX" ] && [ -z "$base" ]; then
        as_root semodule -r rdm 2>/dev/null || true
    fi
    for services in /var/service /etc/runit/runsvdir/default; do
        [ ! -L "$services/rdm" ] || as_root rm "$services/rdm"
    done
    : >"$work/nothing"
    cp "$SHARE/files" "$work/files"
    remove_files "$work/files" "$work/nothing"
    if [ -n "$base" ]; then
        as_root mkdir -p "$(dirname "$OLD_EXTENSION")"
        as_root rm -rf "$OLD_EXTENSION"
        as_root mv "$EXTENSION" "$OLD_EXTENSION"
        as_root systemd-sysext refresh
        as_root rm -rf "$(dirname "$OLD_EXTENSION")"
    else
        for folder in "$SHARE" /usr/lib/runome /usr/share/licenses/runome /usr/lib/rdm /usr/share/rdm /etc/sv/rdm; do
            [ ! -d "$folder" ] || as_root rmdir "$folder" ||
                say "$folder holds files that are not part of RUNOME, so it stays."
        done
    fi
    refresh_system
    say "RUNOME is removed. Your files and settings are still there."
}

# Everything runs from here, so half a download of this script does nothing.
main() {
    archive=
    base=
    version=
    wants_login_screen=
    wants_removal=no
    while [ $# -gt 0 ]; do
        case $1 in
        --login-screen) wants_login_screen=yes ;;
        --keep-login-screen) wants_login_screen=no ;;
        --remove) wants_removal=yes ;;
        --version | --archive)
            [ $# -gt 1 ] || fail "$1 needs a value, see --help"
            if [ "$1" = --version ]; then
                version=${2#v}
            else
                archive=$2
            fi
            shift
            ;;
        --help | -h)
            say "$HELP"
            exit 0
            ;;
        *) fail "the option $1 is not known, see --help" ;;
        esac
        shift
    done
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    if [ -e /etc/NIXOS ] && [ "$wants_removal" = yes ]; then
        remove_from_nixos
    elif [ -e /etc/NIXOS ]; then
        add_to_nixos
    elif [ "$wants_removal" = yes ]; then
        remove_runome
    else
        install_runome
    fi
    # Nothing after this function is read, so a change of this file during the run does no harm.
    exit 0
}

main "$@"
