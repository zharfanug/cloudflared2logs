# Changelog

## v1.0.0 - 2026-12-05

First release: a rewrite of the old script, sharing install and update with the other zn tools. Old instances are not converted (see README, "Upgrading").

### Added
- Install with one command (`curl ... | sudo sh`) to `/opt/cloudflared2logs`, checksum-verified; update with `-U`.
- Local IP database (DB-IP Lite, or MaxMind GeoLite2 with a license key: `geoip -K KEY`), downloaded at install and refreshed monthly. Every request gets a country and network, even when ifconfig.co can't be asked.
- `ls` shows each service's log file and the IP database in use.
- Origin errors are logged (`-> error (...)`), and so are requests with no response after 2 minutes (`-> no response`).
- Weekly log rotation for root services; the service follows the rotated file.
- Requests from IPv6 clients get geo data too.
- Cloudflare's own country header is used when no other source knows the IP.

### Changed
- Commands: `add NAME -t ID`, `ls`, `rm NAME`, `-x` (were `-a`, `-l`, `-rm`); `-e` and `-s` replace `-ge` and `-fe`.
- Needs only `python3` 3.7+: no venv, `pip`, `requests` or `user-agents`.
- ifconfig.co is asked at most once a minute and never holds up the log. Other IPs come from the local database right away; ifconfig.co answers are cached for 30 days.
- Load-balancer health probes are not logged.
- Scripts and tools (curl, python-requests, Go clients, scanners) show as `[Bot]`.

### Fixed
- Each response is matched to its own request: by the Cloudflare ray id when cloudflared sends one, otherwise on the same tunnel connection and origin. Before, overlapping requests could get each other's status (2.4% of responses in a month of real traffic).
- The old version could stop logging silently while its `cloudflared tail` kept running.
- Times sent with nanoseconds (as cloudflared does) are parsed on every Python version.
- `add` checks that cloudflared can read the tunnel's logs before creating the service.
- The queue file no longer grows forever: nothing is kept on disk except the IP cache.
