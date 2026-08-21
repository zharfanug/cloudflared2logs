#!/usr/bin/env python3

import argparse
import json
import re
import signal
import subprocess
import sys
import threading
import time
from datetime import datetime, timezone
from pathlib import Path

import requests
from user_agents import parse as parse_ua

PKG_HOME = Path(__file__).resolve().parent
QUEUE_DIR = PKG_HOME / "queue"
CONFIG_DIR = PKG_HOME / "config"
WHOIS_DIR = PKG_HOME / "whois"

GEO_RATE_LIMIT_SECONDS = 60
GEO_URL = "https://ifconfig.co/json"

FILE_EXCLUDE_PATTERN = re.compile(
  r"\.(png|jpe?g|gif|webp|svg|ico|bmp|avif|woff2?|ttf|eot|otf|css|js|mjs|map|mp3|mp4|wav|ogg|pdf|webmanifest)($|[?&])",
  re.IGNORECASE,
)

HTTP_METHODS = {"GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS", "CONNECT", "TRACE"}

stop_event = threading.Event()


def eprint(*args):
  print(*args, file=sys.stderr, flush=True)


def read_tunnel_id_from_config(name):
  conf_path = CONFIG_DIR / f"{name}.conf"
  if not conf_path.is_file():
    eprint(f"error: config not found for '{name}': {conf_path}")
    sys.exit(1)
  for line in conf_path.read_text().splitlines():
    line = line.strip()
    if line.startswith("TUNNEL_ID="):
      return line.split("=", 1)[1].strip()
  eprint(f"error: TUNNEL_ID missing in {conf_path}")
  sys.exit(1)


def country_flag(iso2):
  if not iso2 or len(iso2) != 2 or not iso2.isalpha():
    return "🏳️"
  return "".join(chr(ord(c) + 0x1F1E6 - ord("A")) for c in iso2.upper())


class GeoLookup:
  """Only ever called from the single consumer thread — no locking needed."""

  def __init__(self):
    self._cache = {}
    self._last_call = 0.0

  def lookup(self, ip):
    if ip in self._cache:
      return self._cache[ip]

    cached = self._load_disk_cache(ip)
    if cached is not None:
      self._cache[ip] = cached
      return cached

    wait = GEO_RATE_LIMIT_SECONDS - (time.monotonic() - self._last_call)
    if wait > 0:
      stop_event.wait(wait)
    self._last_call = time.monotonic()

    info = {"country_iso": "", "country": "", "asn": "", "asn_org": "", "region": "", "timezone": ""}
    try:
      resp = requests.get(GEO_URL, params={"ip": ip}, timeout=10)
      resp.raise_for_status()
      data = resp.json()
      info = {
        "country_iso": data.get("country_iso") or "",
        "country": data.get("country") or "",
        "asn": re.sub(r"(?i)^as", "", data.get("asn") or ""),
        "asn_org": data.get("asn_org") or "",
        "region": data.get("region_name") or "",
        "timezone": data.get("time_zone") or "",
      }
      self._save_disk_cache(ip, info)
    except (requests.RequestException, ValueError) as exc:
      eprint(f"warn: geo lookup failed for {ip}: {exc}")

    self._cache[ip] = info
    return info

  def _load_disk_cache(self, ip):
    path = WHOIS_DIR / f"{ip}.json"
    if not path.is_file():
      return None
    try:
      return json.loads(path.read_text())
    except ValueError:
      return None

  def _save_disk_cache(self, ip, info):
    WHOIS_DIR.mkdir(parents=True, exist_ok=True)
    path = WHOIS_DIR / f"{ip}.json"
    try:
      path.write_text(json.dumps(info))
    except OSError as exc:
      eprint(f"warn: failed to cache geo info for {ip}: {exc}")


def format_ua(ua_string):
  if not ua_string:
    return "-"
  ua = parse_ua(ua_string)
  browser = f"{ua.browser.family} {ua.browser.version_string}".strip()
  os_name = f"{ua.os.family} {ua.os.version_string}".strip()
  if ua.is_bot:
    device = "Bot"
  elif ua.is_tablet:
    device = "Tablet"
  elif ua.is_mobile:
    device = "Mobile"
  else:
    device = "PC"
  return f"{browser} on {os_name} [{device}]"


def parse_iso8601(s):
  s = s.strip()
  if s.endswith("Z"):
    s = s[:-1] + "+00:00"
  return datetime.fromisoformat(s)


def format_timestamp(iso_str):
  local_dt = parse_iso8601(iso_str).astimezone()
  offset_hours = local_dt.utcoffset().total_seconds() / 3600
  if offset_hours == int(offset_hours):
    offset_str = f"UTC{int(offset_hours):+d}"
  else:
    offset_str = f"UTC{offset_hours:+g}"
  return f"{local_dt.strftime('%Y-%m-%d %H:%M:%S')} {offset_str}"


def classify(entry):
  if entry.get("event") != "http":
    return None
  message = entry.get("message", "")
  first_word = message.split(" ", 1)[0] if message else ""
  if first_word.upper() in HTTP_METHODS:
    return "request"
  if first_word.isdigit():
    return "response"
  return None


def header(fields, name):
  values = fields.get("headers", {}).get(name)
  return values[0] if values else None


def request_url(request):
  # fields.path is the URL path with the query string already stripped, so
  # matching against it can't see e.g. "?url=/foo.png" — the query string
  # only survives in the raw "METHOD url HTTP/x.y" message line.
  parts = request.get("message", "").split(" ")
  if len(parts) >= 2:
    return parts[1]
  return request.get("fields", {}).get("path", "")


def print_entry(geo, request, response):
  fields = request.get("fields", {})
  method = request.get("message", "").split(" ", 1)[0]
  path = fields.get("path", "/")
  host = fields.get("host", "-")
  status = response.get("message", "").split(" ", 1)[0]

  ip = header(fields, "Cf-Connecting-Ip") or "-"
  ua_string = header(fields, "User-Agent") or ""
  referer = header(fields, "Referer") or "-"

  geo_info = geo.lookup(ip) if ip != "-" else {}

  # region/timezone may be missing from older on-disk cache entries — .get()
  # rather than indexing keeps those still printable without a KeyError.
  local = geo_info.get("region") or geo_info.get("timezone") or ""
  local_suffix = f" | {local}" if local else ""

  print(f"{method} {path} -> {status} | {host}")
  print(
    f"{country_flag(geo_info.get('country_iso', ''))} [{geo_info.get('country_iso') or '?'}] "
    f"{geo_info.get('asn_org', '')}{local_suffix}"
  )
  print(f"IP: {ip} ASN: {geo_info.get('asn', '')}")
  print(f"UA: {format_ua(ua_string)}")
  print(f"Ref: {referer}")
  print(format_timestamp(response.get("time") or request.get("time")), flush=True)


def reader_thread(tunnel_id, queue_path):
  queue_path.parent.mkdir(parents=True, exist_ok=True)
  backoff = 1
  while not stop_event.is_set():
    eprint(f"info: starting cloudflared tail for {tunnel_id}")
    proc = subprocess.Popen(
      ["cloudflared", "tail", "--output=json", "--event", "http", tunnel_id],
      stdout=subprocess.PIPE,
      stderr=subprocess.PIPE,
      text=True,
      bufsize=1,
    )

    def kill_on_stop():
      stop_event.wait()
      proc.terminate()

    stopper = threading.Thread(target=kill_on_stop, daemon=True)
    stopper.start()

    with queue_path.open("a", buffering=1) as qf:
      for line in proc.stdout:
        line = line.rstrip("\n")
        if not line:
          continue
        qf.write(line + "\n")
        backoff = 1

    proc.wait()
    if stop_event.is_set():
      return
    stderr_tail = proc.stderr.read().strip() if proc.stderr else ""
    eprint(f"warn: cloudflared tail exited (code {proc.returncode}) {stderr_tail}; retrying in {backoff}s")
    stop_event.wait(backoff)
    backoff = min(backoff * 2, 60)


def tail_queue_file(queue_path, offset_path):
  offset = 0
  if offset_path.is_file():
    try:
      offset = int(offset_path.read_text().strip() or 0)
    except ValueError:
      offset = 0

  while not queue_path.is_file() and not stop_event.is_set():
    stop_event.wait(0.5)

  with queue_path.open("r") as qf:
    qf.seek(offset)
    while not stop_event.is_set():
      pos = qf.tell()
      line = qf.readline()
      if not line or not line.endswith("\n"):
        qf.seek(pos)
        stop_event.wait(0.5)
        continue
      yield line
      offset_path.write_text(str(qf.tell()))


def consume(tunnel_id, queue_path, offset_path, exclude_patterns):
  geo = GeoLookup()
  pending = []
  for line in tail_queue_file(queue_path, offset_path):
    try:
      entry = json.loads(line)
    except ValueError:
      continue

    kind = classify(entry)
    if kind == "request":
      pending.append(entry)
    elif kind == "response" and pending:
      request = pending.pop(0)
      url = request_url(request)
      if any(pattern.search(url) for pattern in exclude_patterns):
        continue
      try:
        print_entry(geo, request, entry)
      except Exception as exc:
        eprint(f"warn: failed to format entry: {exc}")


def handle_signal(signum, frame):
  stop_event.set()


def main():
  parser = argparse.ArgumentParser(description="Tail a cloudflared tunnel and print enriched request logs")
  parser.add_argument("--tunnel-id", help="Cloudflare tunnel id")
  parser.add_argument("--name", help="Instance name (reads tunnel id from config if --tunnel-id omitted)")
  parser.add_argument("--exclude", help="Python re pattern; matching request URLs (re.search) are dropped")
  parser.add_argument(
    "--exclude-files",
    action="store_true",
    help="also drop common static file requests (images, fonts, css/js, media)",
  )
  args = parser.parse_args()

  if not args.tunnel_id and not args.name:
    parser.error("one of --tunnel-id or --name is required")

  tunnel_id = args.tunnel_id or read_tunnel_id_from_config(args.name)

  exclude_patterns = []
  if args.exclude:
    try:
      exclude_patterns.append(re.compile(args.exclude))
    except re.error as exc:
      parser.error(f"invalid --exclude pattern: {exc}")
  if args.exclude_files:
    exclude_patterns.append(FILE_EXCLUDE_PATTERN)

  signal.signal(signal.SIGTERM, handle_signal)
  signal.signal(signal.SIGINT, handle_signal)

  queue_path = QUEUE_DIR / f"{tunnel_id}.log"
  offset_path = QUEUE_DIR / f"{tunnel_id}.offset"

  reader = threading.Thread(target=reader_thread, args=(tunnel_id, queue_path), daemon=True)
  reader.start()

  try:
    consume(tunnel_id, queue_path, offset_path, exclude_patterns)
  except KeyboardInterrupt:
    stop_event.set()


if __name__ == "__main__":
  main()
