# What phone-installer puts on the Mac

Everything this tool leaves on the Mac outside this repo folder, and how to remove it. Anything new the tool installs
gets a row here in the same change. `phone-installer setup` copies this file to `~/.phone-installer/README.md`, so the
list is still there if the repo is deleted.

To remove all of it in one go, even without this repo or any app repo: `~/.phone-installer/uninstall.sh`.

Each app keeps its own `MAC_FOOTPRINT.md` for what the app itself puts on the Mac (databases, simulators, caches).

## Runs in the background

| What | Where | Cost | Remove |
| --- | --- | --- | --- |
| One launchd job that installs each registered app's latest main build on the iPhone | `~/Library/LaunchAgents/com.sampocs.phone-installer.plist`, running `~/.phone-installer/phone-installer run` | Nothing stays running. Every 15 min while awake, a few seconds per app (`git fetch`, phone list). Only when an app has a new change, the Mac is plugged in and the phone is reachable: one Release build at a time, several minutes of full CPU and a few GB of memory | `~/.phone-installer/uninstall.sh`. It also removes itself once every registered app's repo is deleted |

## Files outside this repo

| What | Where | Size | Remove |
| --- | --- | --- | --- |
| The job's own copy of the script, its log, the uninstaller and this list | `~/.phone-installer/` | Under 1 MB | `~/.phone-installer/uninstall.sh` |
| Registered apps (`apps/<name>`: where the repo is) and the commit the phone has (`installed/<name>`) | `~/.phone-installer/apps/`, `~/.phone-installer/installed/` | Tiny | `phone-installer unregister <name>`, or the uninstaller |
| One build checkout per app (a git worktree of its repo, with node_modules and the iOS build) | `~/.phone-installer/builds/<name>/` | About 2 to 3 GB each | `phone-installer unregister <name>`, or the uninstaller. Both also remove the worktree from the app repo's `git worktree list` |
