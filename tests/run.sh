#!/usr/bin/env bash
# End-to-end tests for phone-installer on a throwaway home: real git repos, with stand-ins for the Mac-only
# commands (launchctl, pmset, xcrun, osascript) so they also run on Linux. Usage: tests/run.sh
set -euo pipefail

TOOL="$(cd "$(dirname "$0")/.." && pwd)/phone-installer"
# Resolved, since macOS temp folders sit behind the /var -> /private/var symlink and git reports real paths.
WORK=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

export HOME="$WORK/home"
export PHONE_INSTALLER_HOME="$HOME/.phone-installer"
export PHONE_INSTALLER_PLIST="$HOME/Library/LaunchAgents/test.plist"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
STUBS="$WORK/stubs"
# The stand-ins read these files, so a test changes the Mac's power or the phone's presence by writing them.
POWER_FILE="$WORK/power"
PHONE_FILE="$WORK/phone"
mkdir -p "$HOME" "$STUBS"
echo "AC Power" >"$POWER_FILE"
echo "connected" >"$PHONE_FILE"

cat >"$STUBS/pmset" <<EOF
#!/usr/bin/env bash
echo "Now drawing from '\$(cat "$POWER_FILE")'"
EOF
cat >"$STUBS/xcrun" <<EOF
#!/usr/bin/env bash
# Xcode 27's layout: a simulator that is always available, and the phone by UDID with the state under test.
echo "iPhone 17 Pro   11111111-2222-3333-4444-555555555555   available   iPhone 17 Pro   simulator"
echo "Sam's iPhone   00008160-000C7D343688000A (UDID)   \$(cat "$PHONE_FILE")   iPhone 18 Pro (iPhone19,2)   physical"
EOF
cat >"$STUBS/osascript" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$WORK/notifications"
EOF
cat >"$STUBS/launchctl" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$WORK/launchctl"
EOF
chmod +x "$STUBS"/*
export PATH="$STUBS:$PATH"

FAILURES=0
pass() { echo "ok   $1"; }
fail() {
  echo "FAIL $1"
  FAILURES=$((FAILURES + 1))
}
check() {
  local description=$1
  shift
  if "$@"; then pass "$description"; else fail "$description"; fi
}

# An app: a bare origin and a clone of it, whose install command appends the built commit to a file outside the
# repo, the way a real one would put the build on the phone.
make_app() {
  local name=$1 app_paths=$2
  git init -q --bare -b main "$WORK/$name.git"
  git clone -q "$WORK/$name.git" "$WORK/$name"
  mkdir -p "$WORK/$name/app" "$WORK/$name/server"
  echo one >"$WORK/$name/app/screen.txt"
  echo one >"$WORK/$name/server/api.txt"
  cat >"$WORK/$name/phone-install.conf" <<EOF
name=$name
app_paths=$app_paths
prepare=touch prepared
install=git rev-parse HEAD >>"$WORK/$name.installs"
EOF
  git -C "$WORK/$name" add -A
  git -C "$WORK/$name" commit -qm first
  git -C "$WORK/$name" push -q origin main
}

commit_to() {
  local name=$1 file=$2
  echo "$RANDOM" >>"$WORK/$name/$file"
  git -C "$WORK/$name" commit -qam "change $file"
  git -C "$WORK/$name" push -q origin main
}

installs() {
  [ -f "$WORK/$1.installs" ] && wc -l <"$WORK/$1.installs" | tr -d ' ' || echo 0
}

main_sha() {
  git -C "$WORK/$1" rev-parse HEAD
}

run_pass() {
  "$TOOL" run >>"$WORK/run.log" 2>&1
}

# --- setup and register
make_app alpha "app phone-install.conf"
make_app beta ". :(exclude)server"
PATH="$HOME/.claude/rm-guard/abc:$PATH" "$TOOL" setup >/dev/null
check "setup copies the tool, readme and uninstaller" test -x "$PHONE_INSTALLER_HOME/phone-installer" -a -f "$PHONE_INSTALLER_HOME/README.md" -a -x "$PHONE_INSTALLER_HOME/uninstall.sh"
check "setup writes the plist and loads it" grep -q "bootstrap" "$WORK/launchctl"
check "setup schedules the weekly cleanup from its own copy" grep -q "$PHONE_INSTALLER_HOME/mac-cleanup" "$HOME/Library/LaunchAgents/com.sampocs.mac-cleanup.plist"
check "a new install waits for its first Sunday" test -s "$PHONE_INSTALLER_HOME/cleanup/last-pass" -a -x "$PHONE_INSTALLER_HOME/mac-cleanup"
check "the plist runs the copy in ~/.phone-installer" grep -q "$PHONE_INSTALLER_HOME/phone-installer" "$PHONE_INSTALLER_PLIST"
check "the plist PATH drops an agent session's own folder" bash -c "! grep -q /.claude/ '$PHONE_INSTALLER_PLIST'"
check "the plist PATH keeps the rest" grep -q "/usr/bin" "$PHONE_INSTALLER_PLIST"
check "the plist sets a UTF-8 locale for CocoaPods" grep -q "<key>LANG</key><string>en_US.UTF-8" "$PHONE_INSTALLER_PLIST"
check "builds get the performance cores" grep -q "<key>ProcessType</key><string>Standard" "$PHONE_INSTALLER_PLIST"
"$TOOL" register "$WORK/alpha" >/dev/null
"$TOOL" register "$WORK/beta/app" >/dev/null
check "register from a subfolder records the repo root" grep -qx "repo=$WORK/beta" "$PHONE_INSTALLER_HOME/apps/beta"
check "register makes the folder apps' own scripts record manual installs in" test -d "$PHONE_INSTALLER_HOME/installed"
check "register refuses a repo without a config" bash -c "! '$TOOL' register '$WORK' 2>/dev/null"

# --- first pass installs both, one after the other
run_pass
check "first pass installs alpha" test "$(installs alpha)" = 1
check "first pass installs beta" test "$(installs beta)" = 1
check "the prepare step ran in the build checkout" test -f "$PHONE_INSTALLER_HOME/builds/alpha/prepared"
check "the installed commit is recorded" test "$(cat "$PHONE_INSTALLER_HOME/installed/alpha")" = "$(main_sha alpha)"
check "the build copy is the job's own clone of the remote" test "$(git -C "$PHONE_INSTALLER_HOME/builds/alpha" remote get-url origin)" = "$WORK/alpha.git"
check "the app repo gets no worktree" bash -c "! git -C '$WORK/alpha' worktree list | grep -q builds"

# --- nothing new, nothing built
run_pass
check "a pass with nothing new builds nothing" test "$(installs alpha)$(installs beta)" = 11

# --- only app paths count
commit_to alpha server/api.txt
commit_to beta server/api.txt
run_pass
check "a server-only change doesn't rebuild alpha" test "$(installs alpha)" = 1
check "an excluded path doesn't rebuild beta" test "$(installs beta)" = 1
commit_to alpha app/screen.txt
run_pass
check "an app change rebuilds alpha" test "$(installs alpha)" = 2
check "it builds main's newest commit" test "$(tail -1 "$WORK/alpha.installs")" = "$(main_sha alpha)"
check "beta stays untouched" test "$(installs beta)" = 1

# --- waits for power and for the phone
commit_to alpha app/screen.txt
echo "Battery Power" >"$POWER_FILE"
run_pass
check "on battery it waits" test "$(installs alpha)" = 2
echo "AC Power" >"$POWER_FILE"
echo "unavailable" >"$PHONE_FILE"
run_pass
check "without the phone it waits" test "$(installs alpha)" = 2
echo "connected" >"$PHONE_FILE"
run_pass
check "with power and phone back it installs" test "$(installs alpha)" = 3

# --- a manual install recorded by the app's own script counts
commit_to beta app/screen.txt
main_sha beta >"$PHONE_INSTALLER_HOME/installed/beta"
run_pass
check "a commit the app's own script recorded isn't rebuilt" test "$(installs beta)" = 1
commit_to beta app/screen.txt
"$TOOL" mark beta >/dev/null
run_pass
check "mark records main without building" test "$(installs beta)" = 1

# --- a failed install isn't recorded and is retried
commit_to alpha app/screen.txt
sed -i.bak 's/^install=.*/install=exit 3/' "$WORK/alpha/phone-install.conf" && rm "$WORK/alpha/phone-install.conf.bak"
git -C "$WORK/alpha" commit -qam "break install" && git -C "$WORK/alpha" push -q origin main
run_pass
check "a failed install isn't recorded" bash -c "test \"\$(cat '$PHONE_INSTALLER_HOME/installed/alpha')\" != \"\$(git -C '$WORK/alpha' rev-parse HEAD)\""
check "a failed install notifies" grep -q "failed" "$WORK/notifications"
git -C "$WORK/alpha" revert --no-edit HEAD >/dev/null && git -C "$WORK/alpha" push -q origin main
run_pass
check "the next pass retries and installs" test "$(installs alpha)" = 4

# --- a pass never reads the registered repo (macOS keeps background jobs out of ~/Documents)
commit_to beta app/screen.txt
mv "$WORK/beta/.git" "$WORK/beta-git-hidden"
run_pass
check "installs while the registered repo can't be read" test "$(installs beta)" = 2
mv "$WORK/beta-git-hidden" "$WORK/beta/.git"

# --- a repo whose parent folder can't be listed isn't mistaken for a deleted one
printf 'repo=%s\nremote=%s\nbranch=main\n' "$WORK/unlistable/beta" "$WORK/beta.git" >"$PHONE_INSTALLER_HOME/apps/gone-check"
run_pass
check "a repo under an unlistable folder isn't unregistered" test -f "$PHONE_INSTALLER_HOME/apps/gone-check"
# It shares beta's remote and install command, so its own install counted as one of beta's.
rm -rf "$PHONE_INSTALLER_HOME/apps/gone-check" "$PHONE_INSTALLER_HOME/builds/gone-check" "$PHONE_INSTALLER_HOME/installed/gone-check"

# --- one app's unexpected error doesn't stop the queue
commit_to beta app/screen.txt
printf 'repo=%s\nremote=%s\nbranch=no-such-branch\n' "$WORK/alpha" "$WORK/alpha.git" >"$PHONE_INSTALLER_HOME/apps/alpha"
run_pass
check "beta still installs when alpha's check errors" test "$(installs beta)" = 4
printf 'repo=%s\nremote=%s\nbranch=main\n' "$WORK/alpha" "$WORK/alpha.git" >"$PHONE_INSTALLER_HOME/apps/alpha"

# --- a lock left by a dead run is taken over; a live one isn't
commit_to beta app/screen.txt
mkdir "$PHONE_INSTALLER_HOME/run.lock" && echo 999999 >"$PHONE_INSTALLER_HOME/run.lock/pid"
run_pass
check "a stale lock doesn't block installs" test "$(installs beta)" = 5
commit_to beta app/screen.txt
sleep 30 &
mkdir "$PHONE_INSTALLER_HOME/run.lock" && echo $! >"$PHONE_INSTALLER_HOME/run.lock/pid"
run_pass
check "a live run's lock makes the pass skip" test "$(installs beta)" = 5
kill %1 && rm -rf "$PHONE_INSTALLER_HOME/run.lock"

# --- status runs
check "status lists both apps" bash -c "'$TOOL' status | grep -q '^alpha' && '$TOOL' status | grep -q '^beta'"

# --- a deleted repo is unregistered; the last one going removes everything
rm -rf "$WORK/beta"
run_pass
check "a deleted repo is unregistered" test ! -e "$PHONE_INSTALLER_HOME/apps/beta" -a ! -e "$PHONE_INSTALLER_HOME/builds/beta"
check "the tool stays while another app is registered" test -d "$PHONE_INSTALLER_HOME"
"$TOOL" unregister alpha >/dev/null
check "unregister removes the app's clone" test ! -e "$PHONE_INSTALLER_HOME/builds/alpha"
"$TOOL" register "$WORK/alpha" >/dev/null
run_pass
rm -rf "$WORK/alpha"
run_pass
check "losing the last repo uninstalls everything" test ! -e "$PHONE_INSTALLER_HOME" -a ! -e "$PHONE_INSTALLER_PLIST"

# --- a fresh setup with nothing registered stays put
"$TOOL" setup >/dev/null
run_pass
check "a pass with no apps registered leaves the tool installed" test -d "$PHONE_INSTALLER_HOME"

# --- the uninstaller works without the tool's repo
make_app gamma "app"
"$TOOL" register "$WORK/gamma" >/dev/null
run_pass
"$PHONE_INSTALLER_HOME/uninstall.sh" >/dev/null
check "uninstall removes ~/.phone-installer and the plist" test ! -e "$PHONE_INSTALLER_HOME" -a ! -e "$PHONE_INSTALLER_PLIST"
check "uninstall unloads the job" grep -q "bootout" "$WORK/launchctl"
check "uninstall removes the cleanup job too" test ! -e "$HOME/Library/LaunchAgents/com.sampocs.mac-cleanup.plist"

echo
if [ "$FAILURES" -gt 0 ]; then
  echo "$FAILURES failed. Output of the passes:"
  cat "$WORK/run.log"
  exit 1
fi
echo "All passed"
