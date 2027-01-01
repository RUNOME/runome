# RUNOME

A desktop for Linux written in Rust, modeled on GNOME. This repository holds the installer and the releases of the whole desktop.

## Install

```
curl -fsSL https://github.com/RUNOME/runome/releases/latest/download/get-runome.sh | sh
```

Run the same command to update. It installs the whole desktop with its login screen, which shows up after the next start. The installer prints how to go back to the login screen you had, and an update keeps your choice. To keep yours from the beginning:

```
curl -fsSL https://github.com/RUNOME/runome/releases/latest/download/get-runome.sh | sh -s -- --keep-login-screen
```

With systemd you can also change it by hand, for example with `sudo systemctl enable --force rdm`. If the login screen of RUNOME does not start, your old one takes over.

To remove RUNOME, use `--remove` in place of `--keep-login-screen`. Your old login screen comes back then.

## Systems

It runs on x86_64 and aarch64 computers with:

- Arch, Debian 12, Fedora, openSUSE Tumbleweed, Ubuntu 22.04 or newer releases, and distros based on them
- Alpine and Void, with glibc or musl
- systems with a read-only `/usr` and systemd, such as Fedora Silverblue, where it becomes a system extension
- NixOS, where the command adds a module to `/etc/nixos` and says how to turn it on

On other distros the installer adds the programs and names the libraries that are missing.
