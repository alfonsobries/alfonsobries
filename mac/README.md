# Mac app

Menu bar app with the house's air conditioners and VPN, the translator, sites and apps on pause by
schedule, and what fills the disk and the memory. Native SwiftUI, macOS 26 or later.

```sh
scripts/install.sh
```

It builds a Developer ID signed app, installs it in `/Applications` and adds the `espacio` and
`memoria` commands to `~/.local/bin`. The first time a site is
blocked, macOS asks for permission to control each open browser.

## Signing in

The Mac shows a QR code and the iPhone app approves it (`auth/devices` in the API). A code lives ten
minutes and works once. Blocking works without an account.

The VPN goes through the Mac that runs [companion](../companion/README.md). On that same Mac the app
takes the password from the companion's own settings.

The logic of each area is the iPhone's, listed in `project.yml`; the views are the Mac's own.

## The gym

A notice in the morning, a warning before the time, and then every display covered until its time
ends and what was done is answered. The Mac stays awake, so what runs behind goes on. Cancelling
costs more the closer it is: one click in the morning, a typed sentence after the warnings, a long
typed text once covered.

Photos go in `~/Library/Application Support/com.alfonsobries.mac/Fotos`, and only a button opens them.

It is off on each Mac until "Cubrir esta Mac" is turned on. The schedule, the phrases and the history
come from `routines/gimnasio` in the API. The rules are in `ios/App/Routine`, and another routine only
needs its own name and settings.

## The plants

On the days each plant needs water, a notice comes up five minutes before the screens are covered for
three minutes, with which plants and how much. It can be put off once (5 minutes, 15 minutes or an
hour) and never skipped: a day the Mac wasn't used moves to the next one. It opens with "Ya las regué".
It only starts while somebody is using the Mac. "Cubrir esta Mac" turns it on, and the plants come from
`routines/plantas`.

## Asking for time

After something is covered or closed, the panel offers to ask the other parent for time on it. Only
its name and the time travel. An approved request frees that one site or app on this Mac until its
time ends.

## How it blocks

- **Sites**: it asks each open browser for the address of its tabs, every second for the one in
  front, and puts a neutral page over the ones on the list. Other tabs keep working. It doesn't
  touch the network, so it works the same behind a VPN, and in private windows.
- **Browsers it can't ask**, such as Firefox, close while a site is blocked. The lists are in
  `App/Blocking/Browser.swift`.
- **Apps**: it asks them to quit as soon as they open.

While a group is blocked it can't be loosened, from the app or from the terminal: only its schedule or
time the other parent gives opens something. Adding to it is always possible.

Schedules are the ones the iPhone uses: `ios/App/Blocking/BlockSchedule.swift`.

A browser that refuses to show its pages closes after a minute while something is blocked.

## On every Mac

The plan is the same on each of its owner's Macs (`block-plan` in the API, encrypted). Each one sends
its changes and takes the others' every minute (`App/Blocking/PlanSync.swift`). What another Mac
loosened waits here until the group's schedule ends.

## The service

"Proteger esta Mac" in Bloqueo installs `Guard` as a root service. macOS asks for the password once.
It opens the app again when it closes, puts it back when it is deleted, and puts back the plan when
its file is loosened by hand. It only accepts an app signed by this team, and runs from a copy that
only root can change.

Raise `GuardPlace.version` when the service or the format of the plan changes: the app then offers to
update it, with the password.

```sh
sudo /Library/PrivilegedHelperTools/com.alfonsobries.guard --quitar
```

## Adult sites

"Sitios para adultos" is apart from the groups and always on. The Mac downloads HaGeZi's NSFW list
every eight hours, from GitHub or its mirror, and keeps the last good copy when it fails. Nobody can be
asked for time on those sites, and once on it can't be turned off: The iPhone uses Apple's own filter. Only the person it belongs to sees it, on either.

## Disk space

"Espacio" finds what can be deleted: git worktrees, dependencies and builds of each project, Xcode,
simulators, package caches, Docker, AI models, installers, apps, big or repeated files, and a map of
the home folder. Everything chosen waits in one basket until it is reviewed.

- **Ready**: it can be made again, and nobody used its project in the last week.
- **To review**: only by choosing it by hand, with the reason next to it.
- **Stays**: something would be lost. A worktree with changes, with commits that aren't on the remote,
  locked, or with a process working in it can't be chosen, but its dependencies and builds can. Those stay
  too while something is building there or runs from them.

What can be made again is deleted at once. Files, installers and apps go to the Trash, and "Historial"
puts them back. Each thing is checked again right before it goes: `App/Space/SpaceShield.swift` has
what is never touched.

Sizes are what deleting gives back. pnpm and Bun share files between projects, so a `node_modules` can
take 700 MB and free almost nothing.

```sh
espacio                                  # choose with the keyboard
espacio lista --json                     # everything found, deletes nothing
espacio borrar --solo native-builds      # what would go; --si deletes it
espacio borrar --elegir ~/ruta --si      # one thing that needs review
espacio plan 100                         # what costs less to delete to free 100 GB
espacio detalle ~/Worktrees/app/feat     # commits, changes, pull request and sessions
espacio sesiones                         # open Claude sessions and where they work
```

Nothing is searched until somebody asks, and it runs behind other work. A search measures only what is
new and looks up again who uses what; `--profundo` measures everything. An open
Claude Code session counts as using a worktree when it ran a command there: one that is working keeps
it, and one that is waiting asks for review.

Full Disk Access, in System Settings, lets the app see the Trash and the device backups. The command
uses the terminal's own permission.

## Memory

"Memoria" groups the open processes by what they are: an app with its helpers, a simulator, a dev
server with everything it started, a Claude session. It uses the footprint macOS charges to each one,
which counts what is compressed or swapped.

- **Left over**: nobody uses it. A server whose terminal closed, a simulator or emulator no session
  named in two days, a process whose folder was deleted, Gradle waiting with nothing to build.
- **To review**: somebody could be using it, with the reason next to it.
- **In use**: it belongs to a session that is working, to a build, to the sites or to macOS.

It looks when the page opens, and again right before closing something.

```sh
memoria                                  # what is open, who uses it and what is left over
memoria cerrar --proyecto app            # what would close; --si closes it
memoria cerrar --elegir emu:Pixel_9 --si # one of them, by its id
```

`App/Memory/MemoryScan.swift` has the rules.

## Loading groups

```sh
Alfonso=/Applications/Alfonso.app/Contents/MacOS/Alfonso
$Alfonso --importar grupos.json
$Alfonso --sitios "Trabajo" lista.txt
```

```json
{
  "groups": [
    {
      "name": "Trabajo",
      "sites": ["example.com"],
      "apps": ["com.example.app"],
      "rules": [
        {
          "name": "Mañana",
          "days": [0, 1, 2, 3, 4],
          "start": "09:00",
          "end": "13:00"
        }
      ],
      "breaks": [{ "start": "11:00", "length": 10 }]
    }
  ]
}
```

Days go from 0 (Monday) to 6. A group with the same name takes what the file says and keeps the
rest.

## Privacy

This repository is public. Lists live only in
`~/Library/Application Support/com.alfonsobries.mac/bloqueo.json`, readable by their owner. Never
put a real list in the code, tests, commits or messages. The page over a blocked tab and the
command line never name a site.
