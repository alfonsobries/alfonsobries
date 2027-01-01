#!/bin/zsh
# Publishes this Mac's local model to the owner's phone, over Tailscale only.
#
#   install.sh            installs it, starts it at login and lets your iPhones in
#   install.sh phones     notes your iPhones down again, after getting a new one
#   install.sh renew      changes the password; phones get the new one by themselves
#   install.sh uninstall  removes everything it installed
#   install.sh vpn        saves the TP-Link account of the Deco router, for the VPN
#
# Whoever uses one of those iPhones can run commands on this Mac.
set -euo pipefail

here="${0:A:h}"
label="com.alfonsobries.companion"
config="$HOME/.config/alfonsobries-companion"
plist="$HOME/Library/LaunchAgents/$label.plist"
log="$HOME/Library/Logs/alfonsobries-companion.log"
port=48712
opencode_port=48713
voice_port=48714
# Cohere Transcribe 2 Nano (Apache 2.0), always this exact version.
voice_source="https://huggingface.co/ggml-org/cohere-transcribe-2.0-nano-GGUF/resolve/b136349f147af4160b079e667e00601eda37a4a8"
voice_files=(
  cohere-transcribe-2.0-nano-Q8_0.gguf f74c2d3aad7fd4d21a35d4f073c52f773174f23f08e45714310defbc5ca711b7
  mmproj-cohere-transcribe-2.0-nano-Q8_0.gguf 8d63b09ac86cea21f190e35a3e7dabd0a1357499590fa9c7984c6e72c51ef90c
)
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

# Only these devices get the password, by asking for it themselves.
note_phones() {
  tailscale status --json | /usr/bin/python3 -c '
import json, sys
status = json.load(sys.stdin)
mine = [peer for peer in (status.get("Peer") or {}).values() if peer["OS"] == "iOS" and peer["UserID"] == status["Self"]["UserID"]]
open(sys.argv[1], "w").write("".join(peer["ID"] + "\n" for peer in mine))
print("Pueden conectarse: " + (", ".join(peer["HostName"] for peer in mine) or "ningún iPhone. Abre Tailscale en él y corre install.sh phones"))
' "$config/phones"
}

show_address() {
  tailscale status --json | /usr/bin/python3 -c 'import json,sys; print("MACHINE_URL=http://" + json.load(sys.stdin)["Self"]["DNSName"].rstrip(".") + ":" + sys.argv[1])' "$public_port"
}

# Without it everything else works, and the phone doesn't offer voice notes.
download_voice() {
  mkdir -p "$config/voice"
  local name sum
  for name sum in $voice_files; do
    [ -f "$config/voice/$name" ] && continue
    echo "Bajando $name"
    curl -fL --progress-bar -C - --retry 3 -o "$config/voice/$name.part" "$voice_source/$name" || return 1
    if ! echo "$sum  $config/voice/$name.part" | shasum -a 256 -c - >/dev/null; then
      command rm -f "$config/voice/$name.part"
      return 1
    fi
    mv "$config/voice/$name.part" "$config/voice/$name"
  done
}

install_all() {
  need ai; need opencode; need tailscale; need llama-server
  [ -f "$config/password" ] || new_password
  command cp "$here/companion.py" "$here/voice.py" "$here/vpn.py" "$config/"
  download_voice || echo "No se bajó el modelo de voz. Corre install.sh otra vez para tener notas de voz."
  mkdir -p "${plist:h}"
  cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>/usr/bin/python3</string><string>$config/companion.py</string></array>
  <key>EnvironmentVariables</key><dict>
    <key>PATH</key><string>${$(command -v ai):h}:${$(command -v opencode):h}:${$(command -v tailscale):h}:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>COMPANION_PORT</key><string>$port</string>
    <key>COMPANION_OPENCODE_PORT</key><string>$opencode_port</string>
    <key>COMPANION_VOICE_PORT</key><string>$voice_port</string>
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
  note_phones
  echo "La dirección que necesita la API:"
  show_address
}

uninstall() {
  stop_agent
  tailscale serve --http=$public_port --set-path=/companion off 2>/dev/null || true
  tailscale serve --http=$public_port --set-path=/api off 2>/dev/null || true
  command rm -f "$plist" "$config/companion.py" "$config/voice.py" "$config/vpn.py" "$config/password" "$config/phones" "$config/phone.md" \
    "$config/vpn.json" "$config/manuf" "$config/deco_known_hosts" "$config/deco_askpass"
  command rm -rf "$config/__pycache__" "$config/voice"
  security delete-generic-password -s alfonsobries-deco >/dev/null 2>&1 || true
  security delete-generic-password -s alfonsobries-nordvpn >/dev/null 2>&1 || true
  rmdir "$config" 2>/dev/null || true
  echo "Listo. Tus conversaciones siguen en OpenCode y tus archivos en ~/iPhone."
}

# The router takes the TP-Link ID the Deco app signs in with.
save_router_account() {
  printf "Correo de tu cuenta TP-Link: "
  read -r email
  security add-generic-password -U -s alfonsobries-deco -a "$email" -w
  # A new password should be tried now, not after the pause for a wrong one.
  launchctl kickstart -k "gui/$UID/$label" 2>/dev/null || true
  echo "Listo. Abre VPN en la app."
}

case "${1:-install}" in
  install) install_all ;;
  phones) note_phones ;;
  renew) new_password; start_agent ;;
  uninstall) uninstall ;;
  vpn) save_router_account ;;
  *) echo "Uso: install.sh [phones|renew|uninstall|vpn]"; exit 1 ;;
esac
