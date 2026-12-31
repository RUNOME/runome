#!/bin/sh
# Builds every program of RUNOME and collects them in one archive, inside a container of an old distro.
set -eu
RUST_VERSION=1.100.0
# Ubuntu 22.04 has older headers than the bindings of PipeWire need, while its library itself is new enough.
PIPEWIRE_HEADERS=0.3.65
PIPEWIRE_COMMIT=9558a5d5e0360d8af822431c76ee858a8c7495ac
PROGRAMS="rdm runome-session runome-settings-daemon runome-shell runome-control-center rnautilus runome-console runome-text-editor"

if [ $# -ne 3 ]; then
    echo "usage: ./build.sh SOURCES OUTPUT VERSION" >&2
    exit 2
fi
sources=$1
output=$2
version=$3

install_tools() {
    if command -v apt-get >/dev/null; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -q
        apt-get install -qy --no-install-recommends build-essential ca-certificates clang curl git pkg-config \
            libegl-dev libgbm-dev libinput-dev libpam0g-dev libpipewire-0.3-dev libseat-dev libsystemd-dev libudev-dev \
            libwayland-dev libxkbcommon-dev
    else
        apk add --no-cache build-base ca-certificates clang-dev curl git pkgconf \
            eudev-dev libinput-dev libseat-dev libxkbcommon-dev linux-pam-dev mesa-dev mimalloc2 pipewire-dev tar \
            wayland-dev
    fi
}

install_rust() {
    curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs |
        sh -s -- -y --no-modify-path --profile minimal --default-toolchain "$RUST_VERSION"
}

update_pipewire_headers() {
    if pkg-config --atleast-version="$PIPEWIRE_HEADERS" libpipewire-0.3; then
        return
    fi
    headers=$(mktemp -d)
    git -c advice.detachedHead=false clone -q --depth 1 --branch "$PIPEWIRE_HEADERS" \
        https://github.com/PipeWire/pipewire "$headers"
    if [ "$(git -C "$headers" rev-parse HEAD)" != "$PIPEWIRE_COMMIT" ]; then
        echo "The PipeWire sources are not the expected ones." >&2
        exit 1
    fi
    cp -r "$headers/spa/include/spa" /usr/include/spa-0.2/
}

# Writes the licenses of all libraries that become part of the programs into one text.
collect_licenses() {
    cargo_home=${CARGO_HOME:-$HOME/.cargo}
    find "$cargo_home/registry/src" "$cargo_home/git/checkouts" -maxdepth 3 -type f \
        \( -iname 'licen[cs]e*' -o -iname 'copying*' -o -iname 'copyright*' -o -iname 'notice*' \) | sort |
        while read -r file; do
            folder=$(dirname "$file")
            printf '\n== %s/%s\n\n' "$(basename "$folder")" "$(basename "$file")"
            cat "$file"
        done
}

# Tells systems with the C library of Alpine from all others.
library_kind() {
    if [ -f /etc/alpine-release ]; then
        echo musl
    else
        echo glibc
    fi
}

install_tools
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
command -v cargo >/dev/null || install_rust
update_pipewire_headers

kind=$(library_kind)
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$output/target-$kind}"
if [ "$kind" = musl ]; then
    # Graphics drivers are loaded while a program runs, which a static program cannot do.
    export RUSTFLAGS="-C target-feature=-crt-static"
    # The compiler takes much longer with the memory functions of Alpine, which let only one thread in at a time.
    export LD_PRELOAD=/usr/lib/libmimalloc.so.2
fi

name="runome-$version-$(uname -m)-$kind"
tree="$output/$name"
rm -rf "$tree"
mkdir -p "$tree"
for program in $PROGRAMS; do
    echo "== $program"
    (cd "$sources/$program" && cargo build --release --locked)
    DESTDIR="$tree" CARGO_TARGET_DIR="$CARGO_TARGET_DIR" "$sources/$program/install.sh"
done
find "$tree/usr/bin" "$tree/usr/lib/rdm" -type f -exec strip {} +

if [ "$kind" = glibc ]; then
    # Systems with a read-only /usr cannot install this library, so it comes along for them.
    library=$(ldconfig -p | sed -n 's/.*libseat\.so\.1 .* => //p' | head -n 1)
    install -Dm755 "$library" "$tree/usr/lib/runome/libseat.so.1"
    install -Dm644 /usr/share/doc/libseat1/copyright "$tree/usr/share/licenses/runome/libseat"
fi

mkdir -p "$tree/usr/share/runome" "$tree/usr/share/licenses/runome"
collect_licenses | gzip -9n >"$tree/usr/share/licenses/runome/libraries.gz"
echo "$version" >"$tree/usr/share/runome/version"
(cd "$tree" && find . -type f | sed 's/^\.//' | sort) >"$output/files"
echo /usr/share/runome/files >>"$output/files"
mv "$output/files" "$tree/usr/share/runome/files"
# Without entries for folders, those of the system keep their owners and rights.
sed 's/^/./' "$tree/usr/share/runome/files" >"$output/names"
tar -C "$tree" --owner=0 --group=0 --numeric-owner -T "$output/names" -czf "$output/$name.tar.gz"
rm "$output/names"
rm -rf "$tree"
echo "$output/$name.tar.gz"
