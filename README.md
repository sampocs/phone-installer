# phone-installer

Keeps the iPhone on the latest build of each of my apps without anyone watching. One background job on the Mac checks
every 15 minutes while the Mac is awake whether an app's `main` has changes the phone doesn't have yet. If the phone
is reachable, it builds that commit and installs it, whether the Mac is plugged in or on battery. A merge made while
the Mac is closed therefore reaches the phone once the Mac is back.

Apps are built one at a time from a single queue, so three merges at once never mean three iOS builds at once.
Each install posts a macOS notification.

A second job, [mac-cleanup](#weekly-mac-cleanup), clears what working on those apps leaves on the Mac.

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

- Builds only when an iPhone is connected or reachable over Wi-Fi, whether the Mac is plugged in or on battery.
- A failed build isn't recorded, so the next pass retries it; you get a notification pointing at the log.
- A lock keeps passes from overlapping. A lock left by a pass that died (the Mac lost power mid-build) is taken over.
- If an app's repo is deleted, the next pass unregisters it and deletes its build copy. A folder macOS won't let it
  look into never counts as deleted. When the last app goes, the tool uninstalls itself.

## Weekly Mac cleanup

`mac-cleanup` is due every Sunday at 9:00, or the next morning the Mac is on if it was off or offline. It skips apps
with no commits on any branch since their last cleanup, and does nothing when none had any. For the others it deletes:

| What | Only when |
| --- | --- |
| Git worktrees in the app's `.gtrconfig` folder | Every file matches a commit on main or in a merged pull request, no file git ignores (such as `.env`) was changed in it, nothing changed for 3 days, no program or Docker container uses it, and it isn't an open pull request's |
| Xcode builds (`DerivedData`) | Their worktree is gone, or they are the main checkout's and unused for 7 days. Skipped while Xcode is running |
| `Archie <worktree>` simulators | Their worktree is gone, they are shut down, and unused for 3 days |
| Archie's per-worktree Postgres databases | Their worktree is gone, nothing is connected, and they are over 3 days old. Never `archie` or `archie_test` |
| Maestro recordings | Over 3 days old and they name the app's bundle id |
| `<app>-*` files in `/tmp` and `$TMPDIR` | Unchanged for 7 days, with no git checkout inside |

Anything it can't check is kept and logged. It never touches phone-installer's build copies, other projects' files,
shared simulators, Docker images and volumes, or git branches. A deleted worktree's branch stays in the main checkout,
which lists the worktree until `git worktree prune` runs there (the job can't, as it can't read `~/Documents`).

`~/.phone-installer/mac-cleanup dry-run` lists what it would do, `run` does it now, and
`~/.phone-installer/mac-cleanup.log` says what it did. To turn off only the cleanup:
`launchctl bootout gui/$(id -u)/com.sampocs.mac-cleanup; rm ~/Library/LaunchAgents/com.sampocs.mac-cleanup.plist`.

## Tests

`tests/run.sh` and `tests/cleanup.sh` run the tools end to end against real git repos in a throwaway home, with
stand-ins for the Mac-only commands, so they run on Linux too.
