#!/usr/bin/env bash
# End-to-end tests for mac-cleanup on a throwaway home: real git repos and worktrees, with stand-ins for the Mac-only
# commands, GitHub and Docker. Usage: tests/cleanup.sh
set -euo pipefail

TOOL="$(cd "$(dirname "$0")/.." && pwd)/mac-cleanup"
WORK=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

export HOME="$WORK/home"
export PHONE_INSTALLER_HOME="$HOME/.phone-installer"
export MAC_CLEANUP_TEMP_ROOTS="$WORK/tmp"
export MAC_CLEANUP_FETCH_ATTEMPTS=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
STATE="$PHONE_INSTALLER_HOME/cleanup"
WORKTREES="$HOME/.worktrees/archie"
DERIVED="$HOME/Library/Developer/Xcode/DerivedData"
SIMS="$HOME/Library/Developer/CoreSimulator/Devices"
RECORDINGS="$HOME/.maestro/tests"
REPO="$HOME/Documents/archie"
STUBS="$WORK/stubs"
mkdir -p "$STUBS" "$WORKTREES" "$DERIVED" "$SIMS" "$RECORDINGS" "$WORK/tmp" "$PHONE_INSTALLER_HOME/apps" \
  "$PHONE_INSTALLER_HOME/builds" "$STATE" "$HOME/Documents"

stub() {
  { echo '#!/usr/bin/env bash' && cat; } >"$STUBS/$1"
  chmod +x "$STUBS/$1"
}
stub gh <<EOF
[ ! -e "$WORK/github-down" ] || exit 1
cat "$WORK/pulls"
EOF
stub lsof <<EOF
echo "n/"
cat "$WORK/in-use" 2>/dev/null
exit 1
EOF
stub pgrep <<EOF
[ -e "$WORK/xcode-running" ]
EOF
stub plutil <<'EOF'
cat "${!#}"
EOF
stub osascript <<EOF
echo "\$*" >>"$WORK/notifications"
EOF
stub xcrun <<EOF
case "\$2" in
  list) cat "$WORK/simulators.json" ;;
  delete) echo "\$3" >>"$WORK/deleted-simulators" && rm -rf "$SIMS/\$3" ;;
esac
EOF
stub docker <<EOF
case "\$1 \$3" in
  "ps "*) [ ! -e "$WORK/docker-down" ] && echo archie-postgres-1 ;;
  "inspect "*) echo "$WORKTREES/mounted/docker/postgres-init" ;;
  *psql) cat "$WORK/databases" ;;
  *dropdb) echo "\${!#}" >>"$WORK/dropped" ;;
esac
EOF
# Only the weekday is faked, so a test can pick the day.
stub date <<EOF
if [ "\$*" = "+%u" ]; then cat "$WORK/weekday"; else exec $(command -v date) "\$@"; fi
EOF
export PATH="$STUBS:$PATH"

FAILURES=0
check() {
  local description=$1
  shift
  if "$@"; then
    echo "ok   $description"
  else
    echo "FAIL $description"
    FAILURES=$((FAILURES + 1))
  fi
}
gone() { [ ! -e "$1" ]; }

days_ago() {
  date -d "$1 days ago" +%Y%m%d%H%M 2>/dev/null || date -v-"$1"d +%Y%m%d%H%M
}
# Makes everything in $1 look untouched for ten days.
age() {
  find "$1" -exec touch -h -t "$(days_ago 10)" {} +
}
cleanup() {
  "$TOOL" "$@" >"$WORK/last.log" 2>&1 || echo "exit $?" >>"$WORK/last.log"
  cat "$WORK/last.log" >>"$WORK/run.log"
}

# --- an app with one worktree per case; .env is ignored by git, as in the real repos
git init -q --bare -b main "$WORK/archie.git"
git clone -q "$WORK/archie.git" "$REPO" 2>/dev/null
printf '[worktrees]\n\tdir = ~/.worktrees/archie\n' >"$REPO/.gtrconfig"
printf '.env\n.data/\nnode_modules/\n' >"$REPO/.gitignore"
mkdir "$REPO/app" && echo '  bundleIdentifier: "com.sampocs.archie",' >"$REPO/app/app.config.ts"
touch "$REPO/docker-compose.yml"
git -C "$REPO" add -A && git -C "$REPO" commit -qm first && git -C "$REPO" push -q origin main

# $1 name, $2 pull request number: a worktree with one commit of its own, pushed as that pull request.
make_worktree() {
  git -C "$REPO" worktree add -q -b "$1" "$WORKTREES/$1" main
  echo "$1" >"$WORKTREES/$1/feature.txt"
  echo secret >"$WORKTREES/$1/.env"
  git -C "$WORKTREES/$1" add -A && git -C "$WORKTREES/$1" commit -qm "$1"
  [ -z "${2:-}" ] || git -C "$WORKTREES/$1" push -q origin "$1:refs/pull/$2/head"
}
make_worktree merged 1
make_worktree open 2
make_worktree unpushed
make_worktree uncommitted 3
echo edit >>"$WORKTREES/uncommitted/feature.txt"
make_worktree untracked 4
echo new >"$WORKTREES/untracked/new.txt"
make_worktree recent 5
make_worktree running 6
make_worktree closed 7
make_worktree local-commit 8
echo more >"$WORKTREES/local-commit/more.txt"
git -C "$WORKTREES/local-commit" add -A && git -C "$WORKTREES/local-commit" commit -qm more
make_worktree edited-env 9
make_worktree local-data 10
mkdir "$WORKTREES/local-data/.data" && echo rows >"$WORKTREES/local-data/.data/db"
make_worktree mounted 11
mkdir "$WORKTREES/merged/node_modules" && echo built >"$WORKTREES/merged/node_modules/a.js"
git -C "$REPO" worktree add -q -b on-main "$WORKTREES/on-main" main
mkdir "$WORKTREES/notes" && echo hi >"$WORKTREES/notes/a.txt"
printf '1\tmerged\n2\topen\n3\tmerged\n4\tmerged\n5\tmerged\n6\tmerged\n7\tclosed\n8\tmerged\n99\tmerged\n' >"$WORK/pulls"
printf '%s\tmerged\n' 9 10 11 >>"$WORK/pulls"
echo "n$WORKTREES/running/app" >"$WORK/in-use"
age "$WORKTREES"
# Changed after the worktree was made, but long enough ago that it isn't "recent".
for file in edited-env/.env local-data/.data/db merged/node_modules/a.js; do
  touch -t "$(days_ago 5)" "$WORKTREES/$file"
done
touch "$WORKTREES/recent/feature.txt"

git clone -q --no-checkout "$WORK/archie.git" "$PHONE_INSTALLER_HOME/builds/archie"
printf 'repo=%s\nremote=%s\nbranch=main\n' "$REPO" "$WORK/archie.git" >"$PHONE_INSTALLER_HOME/apps/archie"

make_build() {
  mkdir -p "$DERIVED/$1" && echo "$2" >"$DERIVED/$1/info.plist"
  age "$DERIVED/$1"
}
make_build Archie-merged "$WORKTREES/merged/app/ios/Archie.xcworkspace"
make_build Archie-open "$WORKTREES/open/app/ios/Archie.xcworkspace"
make_build Archie-long-gone "$WORKTREES/long-gone/app/ios/Archie.xcworkspace"
make_build Archie-main "$REPO/app/ios/Archie.xcworkspace"
make_build Archie-main-recent "$REPO/app/ios/Archie.xcworkspace"
touch "$DERIVED/Archie-main-recent/info.plist"
make_build Other "$HOME/Documents/other/ios/Other.xcworkspace"
make_build Archie-sibling "$REPO-two/ios/Archie.xcworkspace"

for sim in SIM-MERGED SIM-OPEN SIM-BOOTED SIM-STOCK; do mkdir "$SIMS/$sim"; done
age "$SIMS"
cat >"$WORK/simulators.json" <<EOF
{"devices": {"iOS": [
  {"udid": "SIM-MERGED", "state": "Shutdown", "name": "Archie merged"},
  {"udid": "SIM-OPEN", "state": "Shutdown", "name": "Archie open"},
  {"udid": "SIM-BOOTED", "state": "Booted", "name": "Archie old"},
  {"udid": "SIM-STOCK", "state": "Shutdown", "name": "iPhone 17 Pro"}]}}
EOF
printf '%s 9000\n' archie_merged archie_test_merged_gw0 archie_open archie_test_open_gw1 archie_test_local_commit \
  >"$WORK/databases"

make_recording() {
  mkdir "$RECORDINGS/$1" && echo "appId: $2" >"$RECORDINGS/$1/maestro.log"
}
make_recording 2026-01-01_100000 com.sampocs.archie
make_recording 2026-01-02_100000 com.other.app
age "$RECORDINGS"
make_recording 2026-01-03_100000 com.sampocs.archie

echo log >"$WORK/tmp/archie-backend.log"
echo log >"$WORK/tmp/archiemedes.log"
mkdir -p "$WORK/tmp/archie-clone/.git"
age "$WORK/tmp"
echo log >"$WORK/tmp/archie-new.log"

# --- passes that must delete nothing
echo 3 >"$WORK/weekday"
date +%s >"$STATE/last-pass"
cleanup scheduled
check "a weekday after a recent cleanup does nothing" test ! -s "$WORK/last.log"

cleanup dry-run
check "a dry run names the finished worktree" grep -q "would delete $WORKTREES/merged " "$WORK/last.log"
check "a dry run counts that worktree's build and simulator" \
  test "$(grep -cE "would delete .*(Archie-merged|simulator Archie merged) " "$WORK/last.log")" = 2
check "a dry run deletes nothing" test -d "$WORKTREES/merged" -a -d "$DERIVED/Archie-main" -a -d "$SIMS/SIM-MERGED" \
  -a -f "$WORK/tmp/archie-backend.log" -a ! -e "$WORK/dropped"
check "a dry run doesn't count as a cleanup" test ! -e "$STATE/archie"

touch "$WORK/docker-down"
cleanup dry-run
check "with Docker off, a worktree it might be using stays" grep -q "keep   $WORKTREES/merged: a Docker" "$WORK/last.log"
rm "$WORK/docker-down"

echo $(($(date +%s) + 60)) >"$STATE/archie"
cleanup run
check "an app without commits since its last cleanup is skipped" test -d "$WORKTREES/merged" -a -d "$DERIVED/Archie-main"
check "and nothing is announced" test ! -e "$WORK/notifications"
rm "$STATE/archie"

mv "$WORK/archie.git" "$WORK/offline.git"
echo 5 >"$STATE/last-pass"
cleanup scheduled
check "offline, nothing is deleted" test -d "$WORKTREES/merged" -a -d "$DERIVED/Archie-main"
check "offline doesn't count as this week's cleanup" test "$(cat "$STATE/last-pass")" = 5
mv "$WORK/offline.git" "$WORK/archie.git"

touch "$WORK/github-down" "$WORK/xcode-running"
cleanup run
check "without the pull request list every worktree stays" test -d "$WORKTREES/merged" -a -d "$WORKTREES/on-main"
check "while Xcode runs every build stays" test -d "$DERIVED/Archie-long-gone"
rm "$WORK/github-down" "$WORK/xcode-running" "$STATE/archie"

# --- the Sunday cleanup, with the main checkout out of reach, as ~/Documents is for a background job
make_recording 2026-01-01_110000 com.sampocs.archie
age "$RECORDINGS/2026-01-01_110000"
echo log >"$WORK/tmp/archie-backend.log"
age "$WORK/tmp/archie-backend.log"
: >"$WORK/notifications"
mv "$HOME/Documents" "$WORK/hidden-documents"
echo 7 >"$WORK/weekday"
echo $(($(date +%s) - 6 * 86400)) >"$STATE/last-pass"
cleanup scheduled
mv "$WORK/hidden-documents" "$HOME/Documents"

check "a merged worktree is deleted" gone "$WORKTREES/merged"
check "a worktree with nothing beyond main is deleted" gone "$WORKTREES/on-main"
for name in open unpushed uncommitted untracked recent running closed local-commit notes edited-env local-data mounted; do
  check "kept: the $name worktree" test -e "$WORKTREES/$name"
done
check "a deleted worktree's branch survives" git -C "$REPO" rev-parse -q --verify merged
check "builds of deleted worktrees go" gone "$DERIVED/Archie-merged"
check "builds of worktrees deleted earlier go" gone "$DERIVED/Archie-long-gone"
check "the main checkout's unused build goes" gone "$DERIVED/Archie-main"
check "the main checkout's recent build stays" test -d "$DERIVED/Archie-main-recent"
check "a kept worktree's build stays" test -d "$DERIVED/Archie-open"
check "other projects' builds stay" test -d "$DERIVED/Other" -a -d "$DERIVED/Archie-sibling"
check "only the deleted worktree's simulator goes" test "$(cat "$WORK/deleted-simulators")" = SIM-MERGED
check "only the deleted worktree's databases go" \
  test "$(tr '\n' ' ' <"$WORK/dropped")" = "archie_merged archie_test_merged_gw0 "
check "the app's old recordings go" gone "$RECORDINGS/2026-01-01_110000"
check "other apps' and new recordings stay" \
  test -d "$RECORDINGS/2026-01-02_100000" -a -d "$RECORDINGS/2026-01-03_100000"
check "an old temp file goes" gone "$WORK/tmp/archie-backend.log"
check "new, unrelated and git temp files stay" \
  test -e "$WORK/tmp/archie-new.log" -a -e "$WORK/tmp/archiemedes.log" -a -e "$WORK/tmp/archie-clone"
check "the notification says what was freed and kept" \
  grep -q "Freed .* after archie. Kept 7 worktree" "$WORK/notifications"

cleanup scheduled
check "the same Sunday it doesn't run twice" test ! -s "$WORK/last.log"
echo 1 >"$WORK/weekday"
echo $(($(date +%s) - 8 * 86400)) >"$STATE/last-pass"
cleanup scheduled
check "a missed Sunday is made up on another day" test "$(cat "$STATE/last-pass")" -gt $(($(date +%s) - 86400))

echo
if [ "$FAILURES" -gt 0 ]; then
  echo "$FAILURES failed. Output of the cleanups:"
  cat "$WORK/run.log"
  exit 1
fi
echo "All passed"
