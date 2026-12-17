# AP8220 Tailscale

Both builds use the ARM64 tarball listed by the [Linux stable feed](https://pkgs.tailscale.com/stable/?mode=json&os=linux). The version and SHA256 are fixed in the check job. A GitHub release for another platform need not have a Linux tarball.

Both workflows use `aarch64-linux-gnu-strip --strip-all` to remove debug information and symbols from the two official binaries. Before publication the image check verifies the archive SHA256, strips a fresh copy and compares both files byte for byte. Remote updates install unmodified binaries on the writable overlay, so allow space for the full files.

The OpenWrt feed supplies the init script and UCI defaults. The LuCI package depends on `tailscale-official`. Do not add a `tailscale` package or virtual provider. The official updater checks `apk info --installed tailscale` and uses signed Linux tarballs when that command returns nonzero. The package database records the firmware's version. Use `tailscale version` to see the running installation after an update.

The daemon opts into admin console updates via `TS_ALLOW_ADMIN_CONSOLE_REMOTE_UPDATE=true`. This does not turn on unattended updates. The daemon finds the CLI at `/usr/bin/tailscale`, compares the long versions and invokes `tailscale update --yes`. Both files in `/usr/bin` must be regular files. Compatibility links in `/usr/sbin` support LuCI and procd. The Linux updater calls `/etc/init.d/tailscale restart` after replacement.

## Acceptance on a spare router

Use a separate test identity and local management access. Never copy a production state file onto a second online device.

1. Check LuCI status, the running version, the two real binary paths, and that `apk info --installed tailscale` returns nonzero. Check free overlay and temporary space for the archive and both replacement files.
2. With a newer Linux stable release available, use Update in the Tailscale admin console. Expect a brief interruption during daemon restart.
3. Confirm the node returns online with the same identity, the new daemon and CLI versions match, and LuCI, routes and DNS preferences still work. Check again after reboot.

A later sysupgrade can replace overlay binaries with the versions in the new firmware. Keep the node state and UCI configuration in the backup. Do not restore an old init script or binary over the new image.
