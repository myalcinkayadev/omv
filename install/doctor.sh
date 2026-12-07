#!/usr/bin/env bash
# Checks that the omv setup is healthy and says how to fix what isn't. Exits non-zero when a
# check fails. Without --fix it only reads: it changes no setting, link or process.
# --fix first clears a jam: it kills stuck hs calls, restarts SketchyBar when more than one
# runs, reopens Hammerspoon when it doesn't answer, opens SwipeAeroSpace when it isn't
# running, and builds omv Setup when it's missing. Then it checks as usual.
# Usage: omv doctor [--fix]
# OMV_APPLICATIONS and OMV_FONT_DIRS replace /Applications and the font folders, for tests.

set -uo pipefail

# Physical, as bin/omv's: the Hammerspoon setting and link checks compare this path.
REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
readonly REPO_DIR
# shellcheck source=packages.sh
source "$REPO_DIR/install/packages.sh"
# shellcheck source=hammerspoon.sh
source "$REPO_DIR/install/hammerspoon.sh"
# shellcheck source=aerospace.sh
source "$REPO_DIR/install/aerospace.sh"
# shellcheck source=setup.sh
source "$REPO_DIR/install/setup.sh"
readonly APPLICATIONS=${OMV_APPLICATIONS:-/Applications}
readonly FONT_DIRS=${OMV_FONT_DIRS:-$HOME/Library/Fonts:/Library/Fonts}
readonly USAGE_MARKER='# omv bar usage'
# hs -c can wait for Hammerspoon forever, so the doctor gives it this long. 5 unless a test sets it.
readonly HS_SECONDS=${OMV_HS_SECONDS:-5}
# How long the bar gets to answer --query bar.
readonly BAR_SECONDS=${OMV_BAR_SECONDS:-2}
# An hs -c call running longer than this is stuck: a normal one answers in under a second.
readonly STUCK_SECONDS=60

problems=0

ok() {
  printf '  ✓ %s\n' "$1"
}

problem() {
  problems=$((problems + 1))
  if [ -n "${2:-}" ]; then
    printf '  ✗ %s — fix: %s\n' "$1" "$2"
  else
    printf '  ✗ %s\n' "$1"
  fi
}

section() {
  printf '\n%s\n' "$1"
}

check_tools() {
  section 'Tools'
  local tool fix
  for tool in aerospace sketchybar borders stow jq swiftc luajit gh mo m1ddc nightlight tmux; do
    case $tool in
      aerospace) fix='omv install' ;;
      sketchybar) fix='omv install' ;;
      borders) fix='brew install felixkratz/formulae/borders' ;;
      swiftc) fix='xcode-select --install' ;;
      mo) fix='brew install mole' ;;
      nightlight) fix='brew install smudge/smudge/nightlight' ;;
      *) fix="brew install $tool" ;;
    esac
    if command -v "$tool" >/dev/null 2>&1; then ok "$tool"; else problem "$tool is not installed" "$fix"; fi
  done
}

check_apps() {
  section 'Apps'
  local app cask
  for app in Hammerspoon Ghostty SwipeAeroSpace Zed Helium; do
    case $app in
      SwipeAeroSpace) cask='omv install' ;;
      Helium) cask='brew install --cask helium-browser' ;;
      *) cask="brew install --cask $(printf '%s' "$app" | tr '[:upper:]' '[:lower:]')" ;;
    esac
    if [ -d "$APPLICATIONS/$app.app" ]; then ok "$app"; else problem "$app is not installed" "$cask"; fi
  done
}

font_installed() {
  local dir
  local IFS=:
  for dir in $FONT_DIRS; do
    compgen -G "$dir/JetBrainsMonoNerdFont$1-*" >/dev/null && return 0
  done
  return 1
}

check_fonts() {
  section 'Font'
  local variant
  for variant in Mono Propo; do
    if font_installed "$variant"; then
      ok "JetBrainsMono Nerd Font $variant"
    else
      problem "JetBrainsMono Nerd Font $variant is not installed" 'brew install --cask font-jetbrains-mono-nerd-font'
    fi
  done
}

# brew from the PATH, else from where Homebrew installs it: a shell that never ran Homebrew's
# shellenv has no brew on its PATH. OMV_BREW_PATHS replaces those places, for tests.
homebrew() {
  local candidate IFS=:
  if command -v brew >/dev/null 2>&1; then brew "$@"; return; fi
  for candidate in ${OMV_BREW_PATHS:-/opt/homebrew/bin/brew:/usr/local/bin/brew}; do
    if [ -x "$candidate" ]; then "$candidate" "$@"; return; fi
  done
  return 1
}

# Where install.sh links omv: OMV_BIN_DIR for tests, otherwise Homebrew's commands folder.
# Nothing without either.
omv_link() {
  local folder=${OMV_BIN_DIR:-}
  if [ -z "$folder" ]; then
    folder=$(homebrew --prefix 2>/dev/null || true)
    [ -n "$folder" ] || return 0
    folder=$folder/bin
  fi
  echo "$folder/omv"
}

# aerospace.toml is built, not linked: it must be omv's, and match what omv would build now
# from the defaults and the user's file.
check_aerospace_built() {
  local expected errors
  if aerospace_folder_linked; then
    problem '~/.config/aerospace is still a link' 'omv update'
    return 0
  fi
  if ! aerospace_built_by_omv; then
    problem "aerospace.toml isn't omv's" 'omv reload'
    return 0
  fi
  errors=$(mktemp)
  if ! expected=$(aerospace_build_text 2>"$errors"); then
    problem "$(head -n 1 "$errors")" 'edit it, then omv reload'
    rm -f "$errors"
    return 0
  fi
  rm -f "$errors"
  if [ "$expected" = "$(cat "$AEROSPACE_BUILT")" ]; then ok 'aerospace.toml is built from omv and your settings'
  else problem 'aerospace.toml is out of date' 'omv reload'; fi
}

# The display profile files omv read before ~/.config/omv/workspaces; nothing reads them now.
# Talk-back set to Kokoro, in ~/.config/omv/dictation, without Kokoro installed: Apple's
# voice speaks instead, so it's said here.
check_talk_back_voice() {
  grep -qsE '^[[:space:]]*talk-back voice[[:space:]]*=[[:space:]]*kokoro-' "$HOME/.config/omv/dictation" || return 0
  [ -e "$HOME/.local/share/omv/voice/ready" ] && return 0
  problem "talk-back's Kokoro voice isn't installed" 'omv voice install'
}

check_old_profiles() {
  local name
  for name in displays profiles; do
    [ -e "$HOME/.config/omv/$name" ] || continue
    problem "~/.config/omv/$name isn't read any more" 'move what you need to [workspace] and [screen] in ~/.config/omv/workspaces, then delete it'
  done
}

# ~/.config/omv/workspaces, when there is one: its first line omv can't read, its workspaces
# and screens. A file with one builds today's workspaces until it's fixed.
check_workspaces_file() {
  local file=$HOME/.config/omv/workspaces first
  [ -e "$file" ] || return 0
  if first=$(cd "$REPO_DIR/config/hammerspoon" && luajit workspaces.lua check "$file" 2>&1); then
    ok '~/.config/omv/workspaces'
  else
    problem "~/.config/omv/workspaces $(printf '%s\n' "$first" | head -n 1)" 'edit it'
  fi
}

# ~/.config/omv/recording, when there is one: its first line omv can't read. A workflow
# started with one says so and doesn't start.
check_recording_file() {
  local file=$HOME/.config/omv/recording first
  [ -e "$file" ] || return 0
  if first=$(cd "$REPO_DIR/config/hammerspoon" && luajit recording.lua check "$file" 2>&1); then
    ok '~/.config/omv/recording'
  else
    problem "~/.config/omv/recording $(printf '%s\n' "$first" | head -n 1)" 'edit it'
  fi
}

# A package is linked when each of its files, seen from $HOME, is the file in this repo.
# That holds for a link per file and for a whole folder linked at once.
check_links() {
  section 'Links'
  local package folder file relative missing broken directory link command
  command=$(omv_link)
  if [ -z "$command" ]; then problem "Homebrew isn't installed" 'install it from https://brew.sh'
  elif [ -L "$command" ] && [ "$command" -ef "$REPO_DIR/bin/omv" ]; then ok 'omv command'
  else problem "the omv command isn't linked" 'omv install'; fi
  if [ "$(hammerspoon_config)" = "$HAMMERSPOON_CONFIG" ]; then ok "Hammerspoon loads omv's config"
  else problem "Hammerspoon doesn't load omv's config" 'omv install'; fi
  check_aerospace_built
  check_old_profiles
  check_talk_back_voice
  check_workspaces_file
  check_recording_file
  if [ -e "$SETUP_BINARY" ]; then ok 'omv Setup is built'
  else problem "omv Setup isn't built" 'omv doctor --fix'; fi
  for package in "${CONFIG_PACKAGES[@]}" "${AGENT_PACKAGES[@]}"; do
    folder=$(package_dir "$package")
    missing=()
    while IFS= read -r file; do
      relative=${file#"$folder/$package/"}
      [ "$(realpath "$HOME/$relative" 2>/dev/null)" = "$(realpath "$file")" ] || missing+=("$relative")
    done < <(find "$folder/$package" -type f ! -name '.DS_Store')
    if [ "${#missing[@]}" -eq 0 ]; then
      ok "$package"
    else
      problem "$package is not fully linked: ${missing[*]}" 'omv install'
    fi
  done
  # Links left behind by a file removed from the repo, like an old plugin.
  broken=()
  while IFS= read -r directory; do
    [ -d "$HOME/$directory" ] || continue
    while IFS= read -r link; do
      [[ $(readlink "$link") == *"$(basename "$REPO_DIR")/"* ]] && broken+=("${link#"$HOME/"}")
    done < <(find "$HOME/$directory" -maxdepth 1 -type l ! -exec test -e {} \; -print)
  done < <(for package in "${CONFIG_PACKAGES[@]}" "${AGENT_PACKAGES[@]}"; do
    folder=$(package_dir "$package")
    find "$folder/$package" -type f ! -name '.DS_Store' | sed "s|^$folder/$package/||" | xargs -n1 dirname
  done | sort -u)
  for link in "${broken[@]+"${broken[@]}"}"; do
    problem "broken link: $link" "remove it, or run stow -R for its package"
  done
}

# The last line of what Hammerspoon answers to the Lua in $1, or nothing when it doesn't
# answer in time. hs -c prints any extension Hammerspoon loads before the answer.
# perl's alarm outlives exec, and macOS has no timeout command. hs reads stdin as more Lua
# whenever it isn't a terminal, so it gets /dev/null.
hs_answer() {
  perl -e "alarm $HS_SECONDS; exec @ARGV" hs -c "$1" </dev/null 2>/dev/null | tail -n 1
}

# ps's etime, [[dd-]hh:]mm:ss, in seconds.
etime_seconds() {
  local days=0 rest=$1 hours=0 minutes seconds
  if [[ $rest == *-* ]]; then days=${rest%%-*}; rest=${rest#*-}; fi
  IFS=: read -r -a parts <<< "$rest"
  if [ "${#parts[@]}" -eq 3 ]; then hours=$((10#${parts[0]})); parts=("${parts[@]:1}"); fi
  minutes=$((10#${parts[0]})) seconds=$((10#${parts[1]}))
  echo $((((10#$days * 24 + hours) * 60 + minutes) * 60 + seconds))
}

# "1 stuck hs call" or "3 stuck hs calls".
stuck_calls() {
  if [ "$1" -eq 1 ]; then echo '1 stuck hs call'; else echo "$1 stuck hs calls"; fi
}

# One pid per hs call with -c, timed out or not, that has run longer than STUCK_SECONDS. An
# hs run by hand, as a REPL, isn't a -c call, so it's left alone.
stuck_hs_pids() {
  local pid etime command
  while read -r pid etime command; do
    [[ $command == "hs "* && $command == *" -c "* ]] || continue
    [ "$(etime_seconds "$etime")" -gt "$STUCK_SECONDS" ] && echo "$pid"
  done < <(ps -axo pid=,etime=,command=)
}

# Only the bar itself, which runs with no arguments: sketchybar --set, --query and --trigger
# are commands that share its name, and one blocked in a jam would look like a second bar.
bar_count() {
  local pid etime command count=0
  while read -r pid etime command; do
    [[ $command == sketchybar || $command == */sketchybar ]] && count=$((count + 1))
  done < <(ps -axo pid=,etime=,command=)
  echo "$count"
}

check_running() {
  section 'Running'
  local process stuck bars borders answer
  for process in AeroSpace sketchybar borders Hammerspoon SwipeAeroSpace; do
    if pgrep -x "$process" >/dev/null 2>&1; then ok "$process"; else problem "$process is not running" "open it, or log out and back in"; fi
  done
  # Stuck calls are counted before the doctor asks Hammerspoon anything, so its own call never counts.
  stuck=$(stuck_hs_pids | wc -l | tr -d ' ')
  if [ "$stuck" -eq 0 ]; then ok 'no stuck hs calls'
  else problem "$(stuck_calls "$stuck")" 'omv doctor --fix'; fi
  bars=$(bar_count)
  if [ "$bars" -gt 1 ]; then problem "$bars SketchyBars are running" 'omv doctor --fix'
  elif [ "$bars" -eq 1 ] && bar_answers; then ok 'one SketchyBar'
  elif [ "$bars" -eq 1 ]; then problem "SketchyBar isn't answering" 'omv doctor --fix'; fi
  borders=$(borders_pids_oldest_first | wc -l | tr -d ' ')
  if [ "$borders" -gt 1 ]; then problem "$borders borders are running" 'omv doctor --fix'
  elif [ "$borders" -eq 1 ]; then ok 'one borders'; fi
  # A Hammerspoon that isn't running is named above; asking it would only add a fix that does nothing.
  pgrep -x Hammerspoon >/dev/null 2>&1 || return 0
  if ! command -v hs >/dev/null 2>&1; then
    problem "the hs command isn't installed" "reload Hammerspoon"
    return 0
  fi
  answer=$(hs_answer 'return type(omvToggleSystemMenu)')
  if [ -z "$answer" ]; then
    problem "Hammerspoon isn't answering" 'omv doctor --fix'
  elif [ "$answer" = function ]; then
    ok 'Hammerspoon answers, with the omv config loaded'
  else
    problem "Hammerspoon hasn't loaded the omv config" "reload Hammerspoon, then read its console"
  fi
}

check_setting() {
  local label=$1 domain=$2 key=$3 want=$4
  if [ "$(defaults read "$domain" "$key" 2>/dev/null)" = "$want" ]; then
    ok "$label"
  else
    problem "$label is off" 'omv install, then log out and back in'
  fi
}

check_settings() {
  section 'macOS settings'
  check_setting 'Hidden menu bar' NSGlobalDomain _HIHideMenuBar 1
  check_setting 'One Space across displays' com.apple.spaces spans-displays 1
  check_setting 'No window-opening animation' NSGlobalDomain NSAutomaticWindowAnimationsEnabled 0
  check_setting 'Ctrl+Cmd drag from anywhere' NSGlobalDomain NSWindowShouldDragOnGesture 1
  check_setting "macOS's three-finger swipe turned off" com.apple.AppleMultitouchTrackpad TrackpadThreeFingerHorizSwipeGesture 0
}

check_permissions() {
  section 'Permissions'
  if aerospace list-windows --all >/dev/null 2>&1; then
    ok 'AeroSpace can list windows (Accessibility)'
  else
    problem "AeroSpace can't list windows" 'allow AeroSpace in System Settings > Privacy & Security > Accessibility'
  fi
}

check_claude() {
  section 'Claude usage'
  if grep -qF "$USAGE_MARKER" "$HOME/.claude/statusline-wrapper.sh" 2>/dev/null; then
    ok 'usage line in ~/.claude/statusline-wrapper.sh'
  else
    problem "the Claude usage line isn't in ~/.claude/statusline-wrapper.sh" 'agents/claude-usage.sh add'
  fi
  if grep -qF 'claude-waiting.sh' "$HOME/.claude/settings.json" 2>/dev/null; then
    ok 'waiting hooks in ~/.claude/settings.json'
  else
    problem "the waiting hooks aren't in ~/.claude/settings.json" 'agents/claude-hooks.sh add'
  fi
}

# Codex, OpenCode and pi report their sessions to the bar, each only when it's set up here.
check_agents() {
  [ -d "$HOME/.codex" ] || [ -d "$HOME/.config/opencode" ] || [ -d "$HOME/.pi/agent" ] || return 0
  section 'Other agents'
  if [ -d "$HOME/.codex" ]; then
    if grep -qF 'claude-waiting.sh' "$HOME/.codex/hooks.json" 2>/dev/null; then
      ok 'Codex hooks in ~/.codex/hooks.json (Codex asks once to trust them: /hooks)'
    else
      problem "the Codex hooks aren't in ~/.codex/hooks.json" 'agents/codex-hooks.sh add'
    fi
  fi
  if [ -d "$HOME/.config/opencode" ]; then
    if [ -L "$HOME/.config/opencode/plugins/omv-agent-state.js" ]; then ok 'OpenCode plugin linked'
    else problem "the OpenCode plugin isn't linked" 'omv install'; fi
  fi
  if [ -d "$HOME/.pi/agent" ]; then
    if [ -L "$HOME/.pi/agent/extensions/omv-agent-state.ts" ]; then ok 'pi extension linked'
    else problem "the pi extension isn't linked" 'omv install'; fi
  fi
}

# The bar's pull request count needs gh signed in. A missing gh is already named under Tools.
check_github() {
  command -v gh >/dev/null 2>&1 || return 0
  section 'GitHub'
  if gh auth status >/dev/null 2>&1; then ok 'gh is logged in'; else problem 'gh is not logged in' 'gh auth login'; fi
}

# Waits up to $1 seconds for the command after it to fail.
wait_until_not() {
  local limit=$((SECONDS + $1))
  shift
  while "$@" && [ "$SECONDS" -lt "$limit" ]; do sleep 0.2; done
}

# Every borders, oldest first. It runs with its colours as arguments. AeroSpace starts one
# when it starts, so an AeroSpace that restarted leaves the old one running beside the new.
borders_pids_oldest_first() {
  local pid etime command name
  while read -r pid etime command; do
    name=${command%% *}
    [[ $name == borders || $name == */borders ]] && echo "$(etime_seconds "$etime") $pid"
  done < <(ps -axo pid=,etime=,command=) | sort -rn | awk '{ print $2 }'
}

# A bar whose process runs but answers nothing draws nothing, and a card asking it where to
# open would wait on it. Given BAR_SECONDS to answer; perl's alarm outlives exec.
bar_answers() {
  [ -n "$(perl -e "alarm $BAR_SECONDS; exec @ARGV" sketchybar --query bar 2>/dev/null)" ]
}

# More than one bar, or the only one silent.
bar_jammed() {
  local bars
  bars=$(bar_count)
  [ "$bars" -gt 1 ] || { [ "$bars" -eq 1 ] && ! bar_answers; }
}

has_bars() {
  [ "$(bar_count)" -gt 0 ]
}

hammerspoon_running() {
  pgrep -x Hammerspoon >/dev/null 2>&1
}

hammerspoon_silent() {
  [ -z "$(hs_answer 'return 1')" ]
}

# Silent twice in a row: once may only be Hammerspoon busy with something slow.
hammerspoon_jammed() {
  command -v hs >/dev/null 2>&1 && hammerspoon_silent && hammerspoon_silent
}

has_stuck_calls() {
  [ -n "$(stuck_hs_pids)" ]
}

fix_running() {
  section 'Fixing'
  local stuck fixed=0
  stuck=$(stuck_hs_pids)
  if [ -n "$stuck" ]; then
    printf '%s\n' "$stuck" | xargs kill 2>/dev/null
    wait_until_not 2 has_stuck_calls
    # A call that ignores the stop signal is killed outright.
    stuck_hs_pids | xargs kill -9 2>/dev/null
    echo "  → killed $(stuck_calls "$(printf '%s\n' "$stuck" | wc -l | tr -d ' ')")"
    fixed=1
  fi
  if bar_jammed; then
    pkill -x sketchybar
    wait_until_not 5 has_bars
    has_bars && pkill -9 -x sketchybar
    nohup "$REPO_DIR/config/sketchybar/.config/sketchybar/start.sh" >/dev/null 2>&1 &
    echo '  → restarted SketchyBar'
    fixed=1
  fi
  # The newest borders is the running AeroSpace's; the older ones only draw a second outline.
  local extra
  extra=$(borders_pids_oldest_first | sed '$d')
  if [ -n "$extra" ]; then
    printf '%s\n' "$extra" | xargs kill 2>/dev/null
    echo "  → stopped $(printf '%s\n' "$extra" | wc -l | tr -d ' ') extra borders"
    fixed=1
  fi
  # Only a Hammerspoon that's running but silent: one that isn't running is reported, not opened.
  if hammerspoon_running && hammerspoon_jammed; then
    pkill -x Hammerspoon
    wait_until_not 5 hammerspoon_running
    hammerspoon_running && pkill -9 -x Hammerspoon
    open -a Hammerspoon
    wait_until_not 10 hammerspoon_silent
    echo '  → reopened Hammerspoon'
    fixed=1
  fi
  # SwipeAeroSpace quits without a trace when its permission is missing or it crashes; opening
  # it again is safe. One that isn't installed is reported under Apps, not opened.
  if ! pgrep -x SwipeAeroSpace >/dev/null 2>&1 && [ -d "$APPLICATIONS/SwipeAeroSpace.app" ]; then
    open -a SwipeAeroSpace
    echo '  → opened SwipeAeroSpace'
    fixed=1
  fi
  # omv update runs --fix, so an install from before omv Setup gets it here.
  if [ ! -e "$SETUP_BINARY" ] && build_setup_app; then
    echo '  → built omv Setup'
    fixed=1
  fi
  [ "$fixed" -eq 1 ] || ok 'nothing to fix'
}

print_manual_checks() {
  cat <<'EOF'

Check by hand (macOS doesn't let a script read these), or open Permissions in the system menu (Option+Escape)
  - Screen Recording for Hammerspoon, for the capture menu:
    System Settings > Privacy & Security > Screen & System Audio Recording
  - Calendar access for "omv agenda", for today's events:
    System Settings > Privacy & Security > Calendars
  - Location Services for Hammerspoon, for the weather and the Wi-Fi network's name:
    System Settings > Privacy & Security > Location Services
  - Microphone access for "omv meter", for the Sound card's level meter:
    System Settings > Privacy & Security > Microphone
  - Bluetooth for Hammerspoon, for the Bluetooth card (it also needs: brew install blueutil):
    System Settings > Privacy & Security > Bluetooth
  - Accessibility for SwipeAeroSpace, for three-finger swipes, and for Hammerspoon, for the
    volume and brightness pop-ups:
    System Settings > Privacy & Security > Accessibility
  - Full Disk Access for Hammerspoon, to show Do Not Disturb in the bar and let the Disk card
    count the Trash and app caches it can clean:
    System Settings > Privacy & Security > Full Disk Access
  - A shortcut named "omv Do Not Disturb", for switching Do Not Disturb: in Shortcuts, one
    action, Set Focus: Do Not Disturb, Toggle
EOF
}

case ${1:-} in
  '') fix=0 ;;
  --fix) fix=1 ;;
  *)
    echo 'usage: omv doctor [--fix]' >&2
    exit 2
    ;;
esac

echo 'omv doctor'
[ "$fix" -eq 1 ] && fix_running
check_tools
check_apps
check_fonts
check_links
check_running
check_settings
check_permissions
check_claude
check_agents
check_github
print_manual_checks

echo
if [ "$problems" -eq 0 ]; then
  echo 'No problems found.'
  exit 0
fi
echo "$problems problem(s) found."
exit 1
