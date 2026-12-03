# Wi-Fi Recovery

A continuous Bash watchdog for Linux systems using NetworkManager. It checks internet connectivity, discovers saved Wi-Fi profiles and available wireless adapters, and keeps trying until a working connection is found.

## Requirements

- Linux with NetworkManager and Bash
- systemd for automatic startup
- curl, nmcli, flock, timeout, and standard core utilities

On Ubuntu or Debian: `sudo apt install network-manager curl util-linux coreutils` (if missing). NetworkManager must already manage your wireless devices; do not replace another network manager without planning the migration.

## Quick start

Run a read-only connectivity check:

```bash
bash wifi-recovery.sh --check
```

Run in the foreground:

```bash
bash wifi-recovery.sh
```

Stop with Ctrl+C. Do not run a foreground instance alongside the system service.

## Install at startup (recommended)

From this directory:

```bash
sudo bash install-wifi-recovery.sh
```

The installer copies the script to /usr/local/sbin/wifi-recovery (owned by root), creates /etc/systemd/system/wifi-recovery.service, and enables and starts it. It replaces an existing service with that name, so review any local customizations first. Re-run the installer to deploy updated code.

The service runs system-wide as root, independent of usernames or desktop sessions, and restarts after failure.

```bash
systemctl status wifi-recovery
journalctl -u wifi-recovery -f
sudo systemctl restart wifi-recovery
sudo systemctl stop wifi-recovery
```

## How it works

1. Discover managed, available Wi-Fi adapters (or use the explicitly configured interface).
2. Check each connected adapter using HTTPS probes bound to that interface. Either endpoint returning HTTP 204 is considered successful.
3. Leave working Wi-Fi alone. After three consecutive unsuccessful checks, scan for available networks.
4. Enumerate saved Wi-Fi profiles by priority and recency, preferring the last working profile. Try matching access points, including different bands; try saved hidden profiles even if not visible.
5. Recheck connectivity before and after connection attempts. If none works, wait and repeat indefinitely.

No passwords are embedded or extracted; NetworkManager handles saved credentials. The watchdog respects a disabled Wi-Fi radio and uses a lock to prevent duplicate instances sharing its lock directory.

## Configuration

Set environment variables before running manually, or use `sudo systemctl edit wifi-recovery` to add a systemd drop-in with a [Service] section and Environment= entries.

| Variable | Default | Purpose |
| --- | --- | --- |
| WIFI_IFACE | automatic | Restrict to a particular interface |
| WIFI_INTERVAL | 10 | Seconds between normal checks |
| WIFI_FAIL_LIMIT | 3 | Consecutive failures before recovery |
| WIFI_CONNECT_TIMEOUT | 25 | NetworkManager activation timeout, seconds (1–30) |
| WIFI_BACKOFF | 15 | Delay between unsuccessful recovery rounds, seconds |
| WIFI_PROBE_URL1 | https://www.gstatic.com/generate_204 | Primary HTTPS probe |
| WIFI_PROBE_URL2 | https://cp.cloudflare.com/generate_204 | Secondary HTTPS probe |
| WIFI_LOCK_DIR | runtime directory or user cache | Lock location; system service uses /run/wifi-recovery |

For example:

```ini
[Service]
Environment=WIFI_INTERVAL=15
Environment=WIFI_FAIL_LIMIT=4
```

After editing, restart the service. Probe URLs must return HTTP 204 on success. Probe intervals exclude time spent on checks and recovery.

## Limitations and operational notes

- Only Linux systems using NetworkManager are supported. Windows, macOS and other network managers are outside scope.
- Before login, user-keyring-only credentials may be inaccessible; system-wide saved credentials are recommended for unattended use.
- Captive portals, DNS failures, VPN routing restrictions or blocked probe endpoints may cause recovery attempts even when association succeeds. The watchdog checks internet reachability, not merely association.
- Recovery may switch away from a connected but internet-unreachable network and interrupt traffic. It does not reset the radio, restart NetworkManager, or repair failing hardware.
- A saved profile must be accessible and compatible with the adapter. No unknown networks are joined.
- Do not run separate user and system instances concurrently: their default lock directories differ.
- A periodic probe makes outbound requests to the configured endpoints.
- Tested on Ubuntu with one MediaTek MT7921 adapter: Bash syntax, interface discovery, saved profile enumeration and successful HTTPS connectivity. Actual outage recovery, multiple physical adapters, boot startup and other distributions have not been validated for this portable version.

## Uninstall

```bash
sudo systemctl disable --now wifi-recovery.service
sudo rm /etc/systemd/system/wifi-recovery.service /usr/local/sbin/wifi-recovery
sudo systemctl daemon-reload
```

This does not remove saved Wi-Fi profiles. Remove any custom service drop-ins separately if no longer needed.

## Project files

- wifi-recovery.sh — continuous watchdog and read-only check mode
- install-wifi-recovery.sh — system-wide installation and startup
- README.md — usage and configuration
