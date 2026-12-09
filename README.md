# cloudflared2logs

Readable request logs for a Cloudflare tunnel: every HTTP request through the tunnel, with the client's country, network (ASN), browser and referrer. Run it in a terminal, or as a service per tunnel that writes to a log file.

```
GET / -> 200 | www.example.com
🇯🇵 [JP] SAKURA Internet Inc. | Tokyo
IP: 133.242.0.7 ASN: 9370
UA: Mobile Safari 17.5 on iOS 17.5 [Mobile]
Ref: https://www.google.com/
2026-12-05 21:27:05 UTC+7
```

It reads the tunnel's live log stream (`cloudflared tail`); it does not run the tunnel. `cloudflared tunnel run` must already be running somewhere.

## Install

As root: installs to `/opt/cloudflared2logs` (available to all users as `cloudflared2logs`):

```sh
curl -fsSL https://github.com/zharfanug/cloudflared2logs/releases/latest/download/install.sh | sudo sh
```

Current user only: installs to `~/.local/cloudflared2logs`:

```sh
curl -fsSL https://github.com/zharfanug/cloudflared2logs/releases/latest/download/install.sh | sh
```

No curl? Use `wget -qO- <url> | sh` instead. The installer verifies the download against its published SHA-256 checksum, and downloads the IP database (see [Country and network](#country-and-network)).

**Requires:**
- `python3` 3.7 or newer (standard library only, no pip packages).
- `cloudflared`, logged in for the user who runs cloudflared2logs: `cloudflared tunnel login`. For a service added as root, that means root's login (`/root/.cloudflared/cert.pem`).
- systemd, for services only.

## Usage

```
cloudflared2logs add NAME -t TUNNEL [-e PATTERN] [-s] [-y]
cloudflared2logs ls
cloudflared2logs rm NAME
cloudflared2logs -x NAME
cloudflared2logs -x -t TUNNEL [-e PATTERN] [-s]
cloudflared2logs geoip [-K KEY]
```

| Command | |
|---|---|
| `add NAME` | Create (or replace) and start service `cloudflared2logs@NAME` |
| `ls` | List services, their tunnel, log file and state |
| `rm NAME` | Stop and remove a service (its log file is kept) |
| `-x NAME` | Run service NAME in the foreground (stop the service first) |
| `-x -t TUNNEL` | Print the requests in this terminal (Ctrl-C to stop); nothing is saved |
| `geoip` | Download the IP database now |

| Setting | |
|---|---|
| `-t TUNNEL` | Tunnel id, from `cloudflared tunnel list` |
| `-e PATTERN` | Skip requests whose URL (path and query string) matches this regular expression (Python `re`), e.g. `'^/health'` |
| `-s` | Skip static files: images, fonts, css, js, media |
| `-y` | Replace an existing NAME without asking |
| `-K KEY` | Use MaxMind GeoLite2 with this license key instead of DB-IP Lite (`-K -` reads it from stdin, `-K none` goes back to DB-IP) |

Also: `-U` update, `-v` version, `-h` help.

### Examples

```sh
# Watch a tunnel's requests now, without images/css/js
cloudflared2logs -x -t 6ff42ae2-765d-4adf-8112-31c55c1551ef -s

# Keep a log of it, without health checks
sudo cloudflared2logs add web -t 6ff42ae2-765d-4adf-8112-31c55c1551ef -s -e '^/health'
sudo tail -f /var/log/cloudflared2logs/web.log

sudo cloudflared2logs ls
sudo cloudflared2logs rm web
```

## Services

`add` checks that cloudflared can read the tunnel's logs, then creates a systemd service that starts at boot and restarts if it stops.

| | As root | As another user |
|---|---|---|
| Service | system service | user service (`systemctl --user`) |
| Requests log | `/var/log/cloudflared2logs/NAME.log` | `~/.local/cloudflared2logs/logs/NAME.log` |
| Its own messages | `journalctl -u cloudflared2logs@NAME` | `journalctl --user -u cloudflared2logs@NAME` |
| Log rotation | weekly, 8 weeks kept (`/etc/logrotate.d/cloudflared2logs`) | none |

User services stop at logout unless lingering is on: `sudo loginctl enable-linger USER`.

If cloudflared's log stream drops, it is reconnected (waiting 1 s, then up to 60 s between tries). A request is logged when its response comes. A request with no response after 2 minutes is logged as `-> no response`, and an origin error as `-> error (...)`.

## Country and network

For each client IP:

1. [ifconfig.co](https://ifconfig.co) is asked, at most once a minute (its fair-use limit). Its answers include the region and are kept for 30 days in `state/geo-cache.json`.
2. Otherwise, or if ifconfig.co doesn't answer within 5 seconds, the local IP database is used. It has no region.

The local database is downloaded at install and refreshed monthly by the running services. Sources:
- **DB-IP Lite** (default): [IP to Country Lite](https://db-ip.com/db/download/ip-to-country-lite) and [IP to ASN Lite](https://db-ip.com/db/download/ip-to-asn-lite) by [DB-IP](https://db-ip.com), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). No account needed.
- **MaxMind GeoLite2**: needs a free [MaxMind account](https://www.maxmind.com/en/geolite2/signup) and license key. Set it with `cloudflared2logs geoip -K KEY`, or at install: `curl ... | sudo MAXMIND_LICENSE_KEY=KEY sh`. A key that MaxMind refuses is not kept.

`ls` shows which database is in use and its age.

## Where things live

| As root | As another user | |
|---|---|---|
| `/opt/cloudflared2logs/conf/NAME` | `~/.local/cloudflared2logs/conf/NAME` | A service's settings (written by `add`) |
| `/opt/cloudflared2logs/conf/maxmind.key` | `~/.local/cloudflared2logs/conf/maxmind.key` | MaxMind license key, if set (mode 600) |
| `/opt/cloudflared2logs/geoip/` | `~/.local/cloudflared2logs/geoip/` | IP database |
| `/opt/cloudflared2logs/state/` | `~/.local/cloudflared2logs/state/` | Cached ifconfig.co answers |
| `/var/log/cloudflared2logs/` | `~/.local/cloudflared2logs/logs/` | Request logs |

## Update

```sh
sudo cloudflared2logs -U   # as root
cloudflared2logs -U        # current-user install
```

Running services are restarted on the new version.

## Uninstall

Remove each service first (`cloudflared2logs rm NAME`), then:

```sh
sudo rm -rf /opt/cloudflared2logs /usr/local/bin/cloudflared2logs   # as root
sudo rm -rf /var/log/cloudflared2logs                                # request logs, if not needed
rm -rf ~/.local/cloudflared2logs                                     # current-user install
```

## Upgrading from the old cloudflared2logs (venv, `-a`/`-rm`/`-l`)

This version is a rewrite, and old instances are not converted. Before installing it:
- Stop and remove each old instance: `cloudflared2logs -rm NAME`.
- Delete the old template unit: `/etc/systemd/system/cloudflared2logs@.service` (or `~/.config/systemd/user/cloudflared2logs@.service`).
- Delete `~/.cloudflared2logs`.

Then recreate each instance with `add`:

| Old | New |
|---|---|
| `-a NAME -t ID` | `add NAME -t ID` |
| `-rm NAME` | `rm NAME` |
| `-l` | `ls` |
| `-ge PATTERN` | `-e PATTERN` |
| `-fe` | `-s` |

## License

[GPL-3.0-or-later](LICENSE). The IP data from DB-IP is [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
