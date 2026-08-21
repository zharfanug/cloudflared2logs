# cloudflared2logs

Tail an already-running `cloudflared` tunnel and turn its raw HTTP event
stream into human-readable, geo/ASN/UA-enriched request logs — either as a
one-off in your terminal, or as a managed systemd service per tunnel.

```
GET / -> 200 | 2023.paketbuatibuhaura.com
🇭🇰 [HK] TENCENT-NET-AP-CN - Tencent Building, Kejizhongyi Avenue, CN
IP: 162.62.213.187 ASN: 132203
UA: Mobile Safari 13.0.3 on iOS 13.2.3 [Mobile]
Ref: http://2023.paketbuatibuhaura.com
2026-08-06 21:27:05 UTC+7
```

## How it works

`cloudflared2logs.sh` is a POSIX `sh` wrapper that manages the Python
tailer as a systemd instance per tunnel. It does **not** run the tunnel
itself — `cloudflared tunnel run ...` must already be active. It runs
`cloudflared tail --output=json --event http <tunnel-id>` and:

1. Appends every raw JSON line to `~/.cloudflared2logs/queue/<tunnel-id>.log`
   (durable — a restart resumes from where it left off instead of
   replaying or dropping backlog).
2. Pairs each request with its response (in arrival order) and, for each
   completed request, looks up the client IP's country/ASN via
   [ifconfig.co](https://ifconfig.co), rate-limited to 1 request/minute.
   Results are cached both in memory and on disk at
   `~/.cloudflared2logs/whois/<ip>.json`, so known IPs never re-burn the
   rate-limit budget after a restart.
3. Parses the `User-Agent` header with `user-agents` and prints the
   6-line block shown above to stdout.

## Requirements

- POSIX `sh`, `python3` with the `venv` module (`apt install python3-venv`
  if missing)
- `cloudflared`, already logged in (`cloudflared tunnel login`) and running
  the tunnel you want to watch
- `systemctl` (for `-a`/`-rm`/`-l`; `-x` alone doesn't need it)
- `curl` or `wget` (only used to fetch `cloudflared2logs.py` if it's not
  found next to the script)

Everything else — the venv, `requests`, `user-agents` — is set up
automatically on first `-a`/`-x`.

## Install

```sh
sudo ./install.sh
```

Copies `cloudflared2logs.sh` to `/usr/local/bin/cloudflared2logs`. You can
also just run `./cloudflared2logs.sh` straight from a checkout — the
systemd unit it generates always points back at wherever the script was
actually invoked from, so both ways of running it work as the exec point
for a managed service.

## Usage

```
cloudflared2logs -l
cloudflared2logs -a <name> -t <tunnel id> [-ge <pattern>] [-fe]
cloudflared2logs -rm <name>
cloudflared2logs -x [-a <name>] -t <tunnel id> [-ge <pattern>] [-fe]
```

| Flag | Meaning |
|---|---|
| `-l` | List configured instances as a `NAME \| TUNNEL ID \| STATUS` table. |
| `-a <name> -t <id>` | Register, enable, and start `cloudflared2logs@<name>` for tunnel `<id>`. |
| `-rm <name>` | Stop, disable, and remove instance `<name>`. |
| `-x [-a <name>] -t <id>` | Run in the foreground, printing to the current terminal. This is also literally what the generated systemd unit's `ExecStart` invokes. |
| `-ge <pattern>` | Drop any request whose full URL (path + query string) matches this Python `re` pattern (`re.search`). Only valid with `-a`/`-x`. |
| `-fe` | Also drop common static file requests (images, fonts, css/js, media) via a built-in pattern, so `-ge` stays free for other things like excluding a path. Only valid with `-a`/`-x`. |

Running with no arguments, or an unrecognized flag, prints usage and exits
non-zero.

### Examples

```sh
# quick look, nothing persisted
./cloudflared2logs.sh -x -t e01b9610-eae1-4253-9008-85d6047ef1e5

# same, but drop static assets and an /admin path
./cloudflared2logs.sh -x -t e01b9610-eae1-4253-9008-85d6047ef1e5 -fe -ge '/admin'

# install as a permanent, auto-starting service
cloudflared2logs -a mysite -t e01b9610-eae1-4253-9008-85d6047ef1e5 -fe

cloudflared2logs -l
cloudflared2logs -rm mysite
```

Root runs a system-wide service (`systemctl`, unit in
`/etc/systemd/system/`); any other user gets a `--user` service (unit in
`~/.config/systemd/user/`) — chosen automatically from who invokes `-a`.

## Where things live

| Path | Contents |
|---|---|
| `~/.cloudflared2logs/` | The Python venv itself, plus `cloudflared2logs.py`. |
| `~/.cloudflared2logs/config/<name>.conf` | `TUNNEL_ID`, and `GE_PATTERN`/`FE` if set — also used as the systemd unit's `EnvironmentFile`. |
| `~/.cloudflared2logs/queue/<tunnel-id>.log` | Raw `cloudflared tail` JSON, append-only. |
| `~/.cloudflared2logs/whois/<ip>.json` | Cached ifconfig.co geo/ASN lookup per IP. |
| `/var/log/cloudflared2logs/<name>.log` | Formatted output for a permanent (`-a`) instance — falls back to `~/.cloudflared2logs/logs/<name>.log` if that directory isn't writable (e.g. non-root). |

A plain `-x` run (no systemd involved) only ever prints to the terminal —
it never writes to either log location.

## Excluding noise (`-ge` / `-fe`)

`-ge <pattern>` is matched with `re.search` against the **full request
URL** — path and query string together, e.g.
`/_next/image?url=/img/foo.png&w=1920` — not just the bare path, since
cloudflared's own parsed `path` field already strips the query string.

```sh
# drop specific extensions anywhere in the path or query string
cloudflared2logs -a mysite -t <id> -ge '\.(png|txt|mp3)($|[?&])'
```

`-fe` enables a built-in pattern covering common static assets (images,
fonts, `css`/`js`, media) so you don't have to write that regex yourself;
`-ge` and `-fe` combine (a request is dropped if either matches).
