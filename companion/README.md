# Mac companion

Lets the iOS app chat with the local models on a Mac: pick one, download or delete it, turn it on and off, choose the folder to work in, send files between the two, and talk to it with voice notes. It also turns the home VPN on and off, through the TP-Link Deco router on the Mac's network.

It runs `opencode serve` and a small control server, both bound to `127.0.0.1`, and publishes them on the tailnet with `tailscale serve`. Both ask for the same password. Nothing is reachable from outside the tailnet.

The iPhones signed in to the same Tailscale account when it is installed get that password by themselves. No other device can ask for it. **Whoever uses one of those iPhones can run commands on the Mac and read its files.**

## Requirements

- Tailscale, signed in on the Mac and on the phone
- [OpenCode](https://opencode.ai), configured with the local model
- `llama-server`, from llama.cpp, for the voice notes
- An `ai` command on the `PATH` that runs one model at a time:
  - `ai models --json`: `{"default", "running", "models": [{"id", "name", "detail", "memory", "vision", "size", "downloaded", "installed", "downloading"}]}`
  - `ai start [id]`, `ai stop`, `ai use <id>` (the default, and the one on if any), `ai pull <id> --background`, `ai rm <id>`
  - exit code 3 when the model isn't downloaded, 4 when a window on the Mac is using the one that's on
  - each id is also a model of OpenCode's `local` provider
- `MACHINE_URL` in the API's `.env`, with the address the installer prints. The app learns from it where the Mac is, and only the owner gets it

## Voice notes

A note is written down on the Mac by [Cohere Transcribe 2 Nano](https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano), and the chat model gets the text. The recording never leaves the tailnet.

- `install.sh` downloads it (473 MB). Until then the phone doesn't offer voice notes
- It turns on with the first note, in under a second, and off after 10 minutes without one. On, it takes about 800 MB of memory
- It follows the language of the person, also when they mix Spanish and English
- Notes longer than 30 seconds are cut at their pauses. A note where nobody speaks is not sent

## Home VPN

The VPN app on the phone asks the Mac, and the Mac asks the Deco router. It talks to the router like the Deco app does, over SSH on port 20001, with the system's `ssh`. The router uses one VPN country at a time, for the whole house or only for the devices on its list.

- `./install.sh vpn` saves the TP-Link ID the Deco app signs in with, in the keychain as `alfonsobries-deco`
- Countries come from NordVPN's public API. The first time, the NordVPN service credentials are copied from a profile already on the router into the keychain as `alfonsobries-nordvpn`
- Each country gets a router profile named `NordVPN <code>`. When the router is full (6 profiles), the app's own go first
- Names given to devices in the app stay on the Mac; the router keeps its own. Each device's maker comes from Wireshark's list of address prefixes, downloaded once a month
- A tunnel that doesn't connect in about a minute and a half is turned off, so the house never stays without internet
- After a wrong password it waits 15 minutes before trying again, because the router locks its SSH

```bash
./install.sh            # install, start at login and let your iPhones in
./install.sh phones     # note your iPhones down again, after getting a new one
./install.sh renew      # change the password; phones get the new one by themselves
./install.sh uninstall  # remove everything it installed
./install.sh vpn        # save the TP-Link account of the router, for the VPN
```

On the phone there is nothing to set up: open the app with Tailscale on.

## What it leaves on the Mac

- `~/.config/alfonsobries-companion`: the password, the iPhones, the program, the VPN favorites and device names, the list of device makers, the router's SSH key and the speech model
- `~/Library/LaunchAgents/com.alfonsobries.companion.plist`: starts it at login
- `~/Library/Logs/alfonsobries-companion.log`: its log
- `~/iPhone`: the files sent from the phone, up to 512 MB each, with the voice notes in `Notas de voz`. Uninstalling keeps them
- `~/Projects/ai`: where chats work unless another folder is chosen, and where the phone makes new folders. Uninstalling keeps it
- Two `tailscale serve` paths on port 8712

Conversations live in OpenCode, so they also show up there.

## Tests

```bash
python3 -m unittest test_companion test_voice test_vpn
```
