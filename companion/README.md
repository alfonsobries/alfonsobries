# Mac companion

Lets the iOS app chat with the local model on a Mac and turn that model on and off, and sends files between the two.

It runs `opencode serve` and a small control server, both bound to `127.0.0.1`, and publishes them on the tailnet with `tailscale serve`. Both ask for the same password. Nothing is reachable from outside the tailnet.

**Whoever has the pairing code can run commands on the Mac and read its files from the tailnet.** Treat it like an SSH key.

## Requirements

- Tailscale, signed in on the Mac and on the phone
- [OpenCode](https://opencode.ai), configured with the local model
- An `ia` shell command that understands `ia start` and `ia stop`
- The Xcode command line tools, which draw the QR code

## Use

```bash
./install.sh            # install, start at login and show the pairing code
./install.sh pair       # show the pairing code again
./install.sh renew      # change the password; phones have to pair again
./install.sh uninstall  # remove everything it installed
```

On the phone: Ajustes, Mi Mac, Escanear código.

## What it leaves on the Mac

- `~/.config/alfonsobries-companion`: the password and the program
- `~/Library/LaunchAgents/com.alfonsobries.companion.plist`: starts it at login
- `~/Library/Logs/alfonsobries-companion.log`: its log
- `~/Downloads/iPhone`: the files sent from the phone, up to 512 MB each. Uninstalling keeps them
- Two `tailscale serve` paths on port 8712

Conversations live in OpenCode, so they also show up there.

## Tests

```bash
python3 -m unittest test_companion
```
