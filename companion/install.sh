#!/bin/zsh
# Publishes this Mac's local model to the owner's phone, over Tailscale only.
#
#   install.sh            installs it, starts it at login and shows the pairing code
#   install.sh pair       shows the pairing code again
#   install.sh renew      changes the password; phones have to pair again
#   install.sh uninstall  removes everything it installed
#
# Whoever has the pairing code can run commands on this Mac from the tailnet.
set -euo pipefail

here="${0:A:h}"
label="com.alfonsobries.companion"
config="$HOME/.config/alfonsobries-companion"
plist="$HOME/Library/LaunchAgents/$label.plist"
log="$HOME/Library/Logs/alfonsobries-companion.log"
port=48712
opencode_port=48713
public_port=8712

need() { command -v "$1" >/dev/null || { echo "Falta $1."; exit 1; } }

new_password() {
  mkdir -p "$config"
  chmod 700 "$config"
  (umask 077; openssl rand -hex 24 >"$config/password")
}

stop_agent() { launchctl bootout "gui/$UID/$label" 2>/dev/null || true; }

start_agent() {
  stop_agent
  # launchd takes a moment to forget the previous one.
  for _ in 1 2 3 4 5; do launchctl bootstrap "gui/$UID" "$plist" 2>/dev/null && return; sleep 1; done
  echo "No arrancó. Revisa $log"; exit 1
}

pair() {
  [ -f "$config/password" ] || { echo "Primero corre install.sh"; exit 1; }
  local host name link
  host="$(tailscale status --json | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')"
  name="$(scutil --get ComputerName)"
  link="$(/usr/bin/python3 - "$host" "$name" "$config/password" "$public_port" <<'PY'
import sys
from urllib.parse import urlencode
host, name, password, port = sys.argv[1:]
print("alfonsobries://machine?" + urlencode({"url": f"http://{host}:{port}", "password": open(password).read().strip(), "name": name}))
PY
)"
  swift "$here/qr.swift" "$link"
  echo "En la app: Ajustes, Mi Mac, Escanear código."
}

install_all() {
  need opencode; need tailscale; need swift
  [ -f "$config/password" ] || new_password
  command cp "$here/companion.py" "$config/companion.py"
  mkdir -p "${plist:h}"
  cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>/usr/bin/python3</string><string>$config/companion.py</string></array>
  <key>EnvironmentVariables</key><dict>
    <key>PATH</key><string>${$(command -v opencode):h}:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>COMPANION_PORT</key><string>$port</string>
    <key>COMPANION_OPENCODE_PORT</key><string>$opencode_port</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>$log</string>
  <key>StandardOutPath</key><string>$log</string>
</dict></plist>
PLIST
  start_agent
  tailscale serve --bg --http=$public_port --set-path=/companion "http://127.0.0.1:$port/companion"
  tailscale serve --bg --http=$public_port --set-path=/api "http://127.0.0.1:$opencode_port/api"
  pair
}

uninstall() {
  stop_agent
  tailscale serve --http=$public_port --set-path=/companion off 2>/dev/null || true
  tailscale serve --http=$public_port --set-path=/api off 2>/dev/null || true
  command rm -f "$plist" "$config/companion.py" "$config/password" "$config/phone.md"
  rmdir "$config" 2>/dev/null || true
  echo "Listo. Tus conversaciones siguen en OpenCode y tus archivos en Descargas/iPhone."
}

case "${1:-install}" in
  install) install_all ;;
  pair) pair ;;
  renew) new_password; start_agent; pair ;;
  uninstall) uninstall ;;
  *) echo "Uso: install.sh [pair|renew|uninstall]"; exit 1 ;;
esac
