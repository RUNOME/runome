# RUNOME

A desktop for Linux written in Rust, modeled on GNOME. This repository holds the installer and the releases of the whole desktop.

## Install

```
curl -fsSL https://github.com/RUNOME/runome/releases/latest/download/get-runome.sh | sh
```

Run the same command to update. Your login screen stays as it is, and RUNOME shows up in its list of desktops. To use the login screen of RUNOME as well:

```
curl -fsSL https://github.com/RUNOME/runome/releases/latest/download/get-runome.sh | sh -s -- --login-screen
```

To remove it, use `--remove` in place of `--login-screen`.

## Systems

It runs on x86_64 and aarch64 computers with:

- Arch, Debian 12, Fedora, openSUSE Tumbleweed, Ubuntu 22.04 or newer releases, and distros based on them
- Alpine and Void, with glibc or musl
- systems with a read-only `/usr` and systemd, such as Fedora Silverblue, where it becomes a system extension

On other distros the installer adds the programs and names the libraries that are missing. NixOS is not supported yet.
