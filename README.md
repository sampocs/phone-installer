# phone-installer

Keeps the iPhone on the latest build of each of my apps without anyone watching. One background job on the Mac checks
every 15 minutes while the Mac is awake whether an app's `main` has changes the phone doesn't have yet. If the Mac is
plugged in and the phone is reachable, it builds that commit and installs it on the phone. A merge made while the Mac
is closed therefore reaches the phone once the Mac is back.

Apps are built one at a time from a single queue, so three merges at once never mean three iOS builds at once.
Each install posts a macOS notification.

## Install

```bash
git clone https://github.com/sampocs/phone-installer ~/Documents/Personal/phone-installer   # anywhere works
~/Documents/Personal/phone-installer/phone-installer setup
```

`setup` copies the script to `~/.phone-installer/` and loads the job, so the checkout can move or be deleted
afterwards. Run it again after pulling changes to this repo. [MAC_FOOTPRINT.md](MAC_FOOTPRINT.md) lists everything
it puts on the Mac; `~/.phone-installer/uninstall.sh` removes all of it.

For the commands below, either use the full path `~/.phone-installer/phone-installer` or add an alias:
`alias phone-installer=~/.phone-installer/phone-installer`.

## Add an app

1. Commit a `phone-install.conf` at the app repo's root:

   ```ini
   # Name used in status, notifications and ~/.phone-installer/builds/<name>
   name=archie
   # Git pathspecs: only commits touching these need a new phone build (backend changes ship elsewhere).
   # Space-separated; ":(exclude)dir" works, e.g. ". :(exclude)server :(exclude)docs"
   app_paths=app
   # Run in the build checkout before each install (optional)
   prepare=cd app && npm ci --no-audit --no-fund --loglevel=error
   # Run in the build checkout's root; builds the Release app and installs it on the connected iPhone
   install=scripts/install_ios.sh
   # Optional, defaults to main
   branch=main
   ```

   The job reads this file from `origin/main` on every pass, so changes to it apply once merged.

2. So that installs done by hand count too, end the app's install script with:

   ```bash
   # Tell phone-installer the phone has this commit, so it doesn't rebuild it (no-op when it isn't installed).
   if [ -d "$HOME/.phone-installer/installed" ]; then
     git rev-parse HEAD >"$HOME/.phone-installer/installed/<name>"
   fi
   ```

3. Register the repo on the Mac (any checkout of it): `phone-installer register ~/path/to/app`.
   If the phone already has main's latest build, `phone-installer mark <name>` skips the first build.

## Commands

| Command | What it does |
| --- | --- |
| `phone-installer status` | Per app: the commit the phone has, what's pending, the build copy's size; whether the job is loaded |
| `phone-installer run [name]` | One check-and-install pass now (what the job runs), optionally for one app |
| `phone-installer register <repo>` / `unregister <name>` | Add or drop an app. Unregistering also deletes its build copy |
| `phone-installer mark <name> [sha]` | Record that the phone already has a commit (default: main) without building it |
| `phone-installer log` | Follow the log (`~/.phone-installer/phone-installer.log`) |
| `phone-installer uninstall` | Remove everything (same as `~/.phone-installer/uninstall.sh`) |

## How it behaves

- It builds from its own clone of each app's GitHub remote in `~/.phone-installer/builds/`, never from your checkout.
  macOS won't let a background job read `~/Documents`, so it never needs Full Disk Access, and your checkout's branch
  or uncommitted edits never leak into a phone build.

- Builds only on AC power, and only when an iPhone is connected or reachable over Wi-Fi.
- A failed build isn't recorded, so the next pass retries it; you get a notification pointing at the log.
- A lock keeps passes from overlapping. A lock left by a pass that died (the Mac lost power mid-build) is taken over.
- If an app's repo is deleted, the next pass unregisters it and deletes its build copy. A folder macOS won't let it
  look into never counts as deleted. When the last app goes, the tool uninstalls itself.

## Tests

`tests/run.sh` runs the tool end to end against real git repos in a throwaway home, with stand-ins for the Mac-only
commands (`launchctl`, `pmset`, `xcrun`, `osascript`), so it runs on Linux too.
