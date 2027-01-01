# iOS app

A private SwiftUI app for two people: a chat, and small apps for the air conditioners, storage boxes, expenses, savings, the children's banks, family documents, printing, translations and the home VPN. The watch app controls the air conditioners.

## Run it

The Xcode project is generated. Edit `project.yml`, never the project.

```bash
brew install xcodegen
xcodegen
xcodebuild -scheme Alfonso -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation build
```

Debug builds read `API_URL` and `API_TOKEN` from the environment, so a simulator can use a local API without Sign in with Apple. `php artisan db:seed --class=NativeAppSeeder` fills that API with sample data.

## Tests

- `Alfonso` scheme: unit tests
- `Tour` scheme: walks through every screen and keeps a screenshot of each. It needs a local API and skips itself without one

## Layout

- `App/Core`: API client, realtime, cache, session, push and presence
- `App/Chat`: the assistant. `App/Machine`: the same thread, talking to a Mac through `companion/`. Voice notes work in both: the API writes down the assistant's, and the Mac its own. In debug builds `VOICE_SAMPLE` is a recording to use instead of the microphone
- `App/Climate`, `App/Plugs`, `App/Boxes`, `App/Expenses`, `App/Savings`, `App/Piggy`, `App/Wallet`, `App/Printing`, `App/Translator`, `App/VPN`: the small apps. VPN goes through `companion/` and only Alfonso sees it
- `Watch`, `WatchWidget`: the watch app and its complication
- `Widgets`: home screen widgets and Control Center controls for the VPN and the air conditioners. They read the API token and the Mac pairing from a keychain group the app shares with them

- `PrintShare`: the same print editor in the share sheet of any app

## Wallet

The family's documents, the same for both parents. The iPhone reads a scan on the device (`WalletScan`) and only
suggests the details: someone checks them before saving. Documents and scans are kept on the phone for when there is no
connection, encrypted while it is locked, and erased on sign out. What gets copied leaves the clipboard after ten minutes.

A document is drawn as a 3D object (`WalletModel`). Don't put a `contextMenu` on its screen: it keeps the closed screen
alive, and its scene stops the next one from being drawn. A `Menu` with a primary action doesn't.

The phone's search finds the apps (`OpenAppIntent`) and the names of the documents (`Spotlight`), never what they say.

## The children's banks

Each child has an icon that opens their own bank (`App/Piggy`): the savings as coins in a jar, what they want to buy and how
far they are, and where the money came from. They can look, weigh a treat against a wish, and see what buying one wish does to another; everything that changes
money or wishes goes through `ParentGate` (Face ID or the passcode) first.

Every movement says where the money is (`PiggyPlace`): with the parents, or in the child's own piggy bank at home, which can
be counted again at any time. The jar shows both together, and every wish is measured against all of it. Amounts are whole pesos. Prices and
savings are drawn with the same coin (`PiggyCoin`), so they can be compared by counting. The coins, the jar and the children are
models made in Blender (`Resources/Piggy`); `PiggyJar` gives the coins physics and `PiggyKid` moves the joints. In debug builds `PARENT_GATE=open` skips the parent check.

## Printing

The app talks to the printer directly (IPP over the home wifi, found with Bonjour) instead of going through
AirPrint, so it decides the size, the quality and the ink. `PrintLayout` places every photo or page on the sheet,
and `SheetPainter` draws both the preview and the print. Photos go as JPEG, one sheet per job, because a printer's wifi
is slow; documents go through `AppleRaster`, which keeps text sharp and writes in bands, because the share sheet has
little memory.

There are two printers (`PrinterKind`) and everything starts on the first. The Epson has no AirPrint: `EpsonRaster` writes
the pages in its own language (ESC/P-R) and `EpsonPrinter` sends them to port 9100 and asks how it is doing over SNMP. It
keeps no list of jobs and drops what it doesn't understand without an error, so a print counts as done when its count of
printed sheets goes up.

## Scanning

`EpsonScanner` reads the glass of the same Epson over the wifi (ESC/I-2, port 1865). It answers with a JPEG that arrives
from top to bottom, and `ScanPreview` draws what there is so far. The scanner stays locked to whoever is using it, so every
way out ends with `FIN` and the unlock. `ScannedPage` finds the sheet and straightens it, which a simulator can't do.
Scans live in the temporary folder until the app starts again.

A simulator reaches the real printers of the house, and doesn't ask for the local network permission. In debug builds `PRINTER` stands in for a printer
(`ready`, `paper`, `missing`, `wifi`, `denied`) and `PRINT_FILES` opens files, split by `|`.

## Presence

The phone reports when it leaves or reaches the house, and the API decides what to do with the air conditioners. Two signals watch for it, a `CLMonitor` zone and significant location changes, because either one can miss a crossing. Both need location access set to Always with precise location.

## Blocking

The shield asks for 15 minutes or 1 hour, or opens Bloqueo to choose the time and write a message. Only the app may touch the shields: the widget reads `BlockBoard`, and its buttons are `LiveActivityIntent`s so the system runs them in the app.

## The gym

`App/Routine` has the rules the phone and the Mac share. On the phone, the chosen apps get their own
shield (`GymBlock`) from the start until it is answered on any device; the monitor extension puts it up
with the app closed, and a silent push takes it down when the answer comes from the Mac.
