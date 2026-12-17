# Mac companion

Lets the iOS app chat with the local model on a Mac and turn that model on and off, and sends files between the two.

It runs `opencode serve` and a small control server, both bound to `127.0.0.1`, and publishes them on the tailnet with `tailscale serve`. Both ask for the same password. Nothing is reachable from outside the tailnet.

The iPhones signed in to the same Tailscale account when it is installed get that password by themselves. No other device can ask for it. **Whoever uses one of those iPhones can run commands on the Mac and read its files.**

## Requirements

- Tailscale, signed in on the Mac and on the phone
- [OpenCode](https://opencode.ai), configured with the local model
- An `ia` shell command that understands `ia start` and `ia stop`
- `MACHINE_URL` in the API's `.env`, with the address the installer prints. The app learns from it where the Mac is, and only the owner gets it

## Use

```bash
./install.sh            # install, start at login and let your iPhones in
./install.sh phones     # note your iPhones down again, after getting a new one
./install.sh renew      # change the password; phones get the new one by themselves
./install.sh uninstall  # remove everything it installed
```

On the phone there is nothing to set up: open the app with Tailscale on.

## What it leaves on the Mac

- `~/.config/alfonsobries-companion`: the password, the iPhones and the program
- `~/Library/LaunchAgents/com.alfonsobries.companion.plist`: starts it at login
- `~/Library/Logs/alfonsobries-companion.log`: its log
- `~/iPhone`: the files sent from the phone, up to 512 MB each. Uninstalling keeps them
- Two `tailscale serve` paths on port 8712

Conversations live in OpenCode, so they also show up there.

## Tests

```bash
python3 -m unittest test_companion
```
