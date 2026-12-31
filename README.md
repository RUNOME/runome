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
