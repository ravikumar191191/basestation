#!/bin/bash
#
# basestation restore: set up this Mac from your profile.
#
# Order matters. Everything that needs you (passwords, sign-ins, a few
# questions) happens in the first ~15 minutes. Then it tells you to walk away
# while it installs. The guided login checklist comes last.
#
# It never deletes anything. Whatever it would replace goes to
# ~/.basestation/backup/<time>/ first. Run it again any time: finished steps
# are skipped, and a run that stopped (crash, restart) picks up where it left off.
#
# Run `bash restore.sh --help` for options.

# shellcheck disable=SC2088  # "~/..." strings are display paths
VERSION="0.2.0"

usage() {
  cat <<'EOF'
basestation restore: set up this Mac from your profile.

Usage:
  bash restore.sh --profile OWNER/basestation-profile   first run on a new Mac
  bash restore.sh                                       resume, or rerun everything
  bash restore.sh --dry-run                             show what would happen; change nothing
  bash restore.sh --only STEP                           run one step again (see --list)
  bash restore.sh --list                                list the steps and whether they're done
  bash restore.sh --doctor                              check this Mac against the profile

--profile also takes a folder, for a profile that's already on this Mac.
EOF
}

# ---------------------------------------------------------------- arguments --

DRY=0; ONLY=""; MODE="run"; PROFILE_ARG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --profile) PROFILE_ARG="${2:-}"; shift ;;
    --dry-run) DRY=1 ;;
    --only)    ONLY="${2:-}"; shift ;;
    --list)    MODE="list" ;;
    --doctor)  MODE="doctor" ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac
  shift
done

# ------------------------------------------------------------------- basics --

if [ -t 1 ]; then BOLD=$'\033[1m'; DIM=$'\033[2m'; YEL=$'\033[33m'; GRN=$'\033[32m'; RED=$'\033[31m'; RST=$'\033[0m'
else BOLD=""; DIM=""; YEL=""; GRN=""; RED=""; RST=""; fi

ROOT="$HOME/.basestation"
STATE="$ROOT/state"            # step<TAB>done<TAB>when
ANSWERS="$ROOT/answers"        # KEY=value, remembered between runs
REPORT="$ROOT/report.tsv"      # status<TAB>step<TAB>message
STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP="$ROOT/backup/$STAMP"
LOG="/dev/null"
STEP="start"
TAB=$(printf '\t')
US=$'\037'   # field separator for reading TSVs: unlike a tab, it doesn't merge empty columns

TTY=/dev/tty
(exec </dev/tty) 2>/dev/null || TTY=/dev/stdin

say()  { printf '%s\n' "$*"; }
note() { printf '   %s\n' "$*"; }
ok()   { printf '   %s✓%s %s\n' "$GRN" "$RST" "$*"; }
warn() { printf '   %s!%s %s\n' "$YEL" "$RST" "$*"; echo "WARN [$STEP] $*" >>"$LOG"; }
die()  { printf '%s✗ %s%s\n' "$RED" "$*" "$RST" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
dry()  { [ "$DRY" = 1 ]; }

# run CMD...: run it, or in a dry run just say it.
run() {
  if dry; then printf '   %swould run:%s %s\n' "$DIM" "$RST" "$*"; return 0; fi
  echo "+ $*" >>"$LOG"
  "$@"
}
# quietly: run, keeping output in the log
quietly() {
  if dry; then printf '   %swould run:%s %s\n' "$DIM" "$RST" "$*"; return 0; fi
  echo "+ $*" >>"$LOG"
  "$@" >>"$LOG" 2>&1
}

ask_yn() {  # ask_yn "Question" y|n → returns 0 for yes
  local q="$1" def="${2:-n}" a hint="[y/N]"
  [ "$def" = y ] && hint="[Y/n]"
  if dry || [ ! -t 0 ]; then note "$q $hint → ${def} (default)"; [ "$def" = y ]; return; fi
  printf '   %s %s ' "$q" "$hint"; read -r a
  [ -z "$a" ] && a="$def"
  case "$a" in [Yy]*) return 0 ;; *) return 1 ;; esac
}
pause() {  # pause "message": wait for Enter
  if dry || [ ! -t 0 ]; then note "$1 (would wait for Enter)"; return 0; fi
  printf '   %s%s%s ' "$BOLD" "$1" "$RST"; read -r _
}

answer() { [ -f "$ANSWERS" ] && sed -n "s/^$1=//p" "$ANSWERS" | tail -n1; }
remember() {  # remember KEY value (a dry run remembers in a throwaway copy)
  { [ -f "$ANSWERS" ] && grep -v "^$1=" "$ANSWERS"; printf '%s=%s\n' "$1" "$2"; } >"$ANSWERS.tmp" && mv "$ANSWERS.tmp" "$ANSWERS"
}

is_done() { [ -f "$STATE" ] && grep -q "^$1${TAB}done" "$STATE"; }
mark_done() {
  dry && return 0
  { [ -f "$STATE" ] && grep -v "^$1$TAB" "$STATE"; printf '%s\tdone\t%s\n' "$1" "$(date '+%Y-%m-%d %H:%M')"; } >"$STATE.tmp" && mv "$STATE.tmp" "$STATE"
}
rep() {  # rep done|skipped|needs-you MESSAGE
  dry && return 0
  printf '%s\t%s\t%s\n' "$1" "$STEP" "$2" >>"$REPORT"
}
rep_reset() { dry && return 0; [ -f "$REPORT" ] && { grep -v "^[^$TAB]*$TAB$1$TAB" "$REPORT" >"$REPORT.tmp"; mv "$REPORT.tmp" "$REPORT"; }; }

backup() {  # backup PATH: move it into today's backup folder (never delete)
  local p="$1" rel
  [ -e "$p" ] || [ -L "$p" ] || return 0
  rel=${p#"$HOME"/}
  if dry; then printf '   %swould back up:%s ~/%s\n' "$DIM" "$RST" "$rel"; return 0; fi
  mkdir -p "$(dirname "$BACKUP/$rel")" && mv "$p" "$BACKUP/$rel"
}

tl() { case "$1" in "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;; *) printf '%s' "$1" ;; esac; }
lines_of() { [ -f "$1" ] && grep -v '^[[:space:]]*#' "$1" | sed 's/[[:space:]]*#.*$//; s/[[:space:]]*$//' | grep .; }
tokens()   { lines_of "$1" | awk '{print $1}'; }
app_name() { grep -E "^$1[[:space:]]" "$2" 2>/dev/null | sed -n 's/.*# *//p' | head -n1; }

# ----------------------------------------------------------- secrets helpers --

SECRETS_FILE="$HOME/.config/basestation/secrets.env"

# fill_secrets FILE: replace "NAME": "__REDACTED__" (and NAME = / NAME: / NAME=)
# with the value from secrets.env. Prints how many placeholders are left.
fill_secrets() {
  [ -f "$1" ] || { echo 0; return; }
  perl -e '
    my ($file, $env) = @ARGV; my %v;
    if (open my $e, "<", $env) { while (<$e>) { if (/^export ([A-Za-z_][A-Za-z0-9_]*)=\x27(.*)\x27$/) { my ($k, $x) = ($1, $2); $x =~ s/\x27\\\x27\x27/\x27/g; $v{$k} = $x } } }
    local $/; open my $f, "<", $file or exit; my $s = <$f>; close $f;
    sub esc { my $x = shift; $x =~ s/(["\\])/\\$1/g; $x }
    $s =~ s{("?)([A-Za-z_][A-Za-z0-9_]*)("?\s*[:=]\s*)("?)__REDACTED__("?)}{ exists $v{$2} ? "$1$2$3$4" . ($4 ? esc($v{$2}) : $v{$2}) . $5 : "$1$2$3$4__REDACTED__$5" }ge;
    open my $o, ">", $file or exit; print $o $s; close $o;
    my $left = () = $s =~ /__REDACTED__/g; print "$left\n";
  ' "$1" "$SECRETS_FILE"
}

# install_file SRC DEST: copy a config file into place (backing up what's there)
# and fill in secrets. Reports anything still missing.
install_file() {
  local src="$1" dest="$2" left
  [ -f "$src" ] || return 0
  if [ -f "$dest" ] && cmp -s "$src" "$dest"; then return 0; fi
  if dry; then printf '   %swould install:%s %s\n' "$DIM" "$RST" "$(tl "$dest")"; return 0; fi
  backup "$dest"
  mkdir -p "$(dirname "$dest")" && cp "$src" "$dest"
  left=$(fill_secrets "$dest")
  [ "${left:-0}" -gt 0 ] && rep needs-you "$(tl "$dest"): $left secret(s) still missing; search the file for __REDACTED__"
  return 0
}
install_tree() {  # install_tree SRC-DIR DEST-DIR
  [ -d "$1" ] || return 0
  (cd "$1" && find . -type f | sed 's|^\./||') | while IFS= read -r rel; do install_file "$1/$rel" "$2/$rel"; done
}

# -------------------------------------------------------- homebrew helpers --

BREW=""
find_brew() { for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do [ -x "$b" ] && { BREW="$b"; return 0; }; done; return 1; }

# Is there a prebuilt download (bottle) of this formula for this Mac? If not,
# Homebrew would compile it, which on Intel can take hours.
bottled() {
  [ "$(uname -m)" = arm64 ] && return 0
  local ver
  ver=$(sw_vers -productVersion 2>/dev/null | cut -d. -f1)
  "$BREW" info --json=v2 "$1" 2>/dev/null | perl -MJSON::PP -e '
    my $osv = shift; my %rank = (monterey => 12, ventura => 13, sonoma => 14, sequoia => 15, tahoe => 26);
    local $/; my $d = eval { decode_json(<STDIN>) } or exit 1;
    my $f = $d->{formulae}[0] or exit 1;
    my $files = $f->{bottle}{stable}{files} || {};
    for my $k (keys %$files) { exit 0 if $k eq "all"; next if $k =~ /arm64|linux/; exit 0 if ($rank{$k} || 99) <= $osv }
    exit 1' "${ver:-15}"
}

cask_install() {  # cask_install TOKEN [App Name]
  local tok="$1" name="$2" out
  if [ -n "$name" ] && [ -d "/Applications/$name.app" ]; then ok "$name (already installed)"; return 0; fi
  if ! dry && "$BREW" list --cask "$tok" >/dev/null 2>&1; then ok "${name:-$tok} (already installed)"; return 0; fi
  if dry; then printf '   %swould install:%s %s\n' "$DIM" "$RST" "${name:-$tok}"; return 0; fi
  if out=$("$BREW" install --cask "$tok" 2>&1); then ok "${name:-$tok}"; echo "$out" >>"$LOG"; return 0; fi
  echo "$out" >>"$LOG"
  case "$out" in
    *[Aa][Rr][Mm]64*|*"Apple Silicon"*|*"arch:"*) warn "${name:-$tok}: no Intel version"; rep needs-you "${name:-$tok}: no Intel version through Homebrew; check the vendor's site or use the web version" ;;
    *"No Cask with this name"*|*"No available cask"*) warn "${name:-$tok}: Homebrew doesn't know this name"; rep needs-you "${name:-$tok}: no Homebrew cask called $tok; download it yourself" ;;
    *) warn "${name:-$tok}: install failed (see log)"; rep needs-you "${name:-$tok}: install failed; try: brew install --cask $tok" ;;
  esac
}

# ------------------------------------------------------------ the steps --
# id|title|who   (who: auto = runs alone, you = needs you)

STEPS='preflight|Check this Mac|auto
updates|macOS updates|you
foundations|Developer tools, Homebrew, mise|auto
github|Sign in to GitHub and fetch your profile|you
ssh-key|New SSH key for this Mac|you
secrets|Unlock Bitwarden and load your secrets|you
questions|A few questions, then you can walk away|you
app-store|App Store apps|you
essentials|Essential apps|auto
apps|Everything else|auto
tools|Dev tools and runtimes|auto
dotfiles|Config files|auto
editors|Editors and extensions|auto
ai-tools|AI coding tools|auto
macos|macOS settings and Dock|auto
repos|Clone your code|auto
files|Copy your files from the old Mac|auto
checklist|Your checklist: apps to download and sign-ins|you
report|Report|auto'

PROFILE="$HOME/basestation-profile"
pconf() { [ -f "$PROFILE/profile.conf" ] && sed -n "s/^$1=//p" "$PROFILE/profile.conf" | tail -n1; }

# 1 ----------------------------------------------------------------- preflight
step_preflight() {
  local model osv arch free
  arch=$(uname -m); osv=$(sw_vers -productVersion 2>/dev/null); model=$(sysctl -n hw.model 2>/dev/null)
  note "macOS ${osv:-?} on ${model:-?} ($( [ "$arch" = arm64 ] && echo "Apple Silicon" || echo "Intel"))"
  free=$(df -g "$HOME" 2>/dev/null | awk 'NR==2 {print $4}')
  [ -n "$free" ] && [ "$free" -lt 30 ] && warn "only ${free} GB free; apps and files may not fit"
  if [ "$arch" != arm64 ]; then
    note "Intel Mac: dev tools come prebuilt through mise; Homebrew formulae that would compile are skipped and listed."
    note "macOS 26 is the last macOS for Intel, and Homebrew stops supporting Intel in September 2027."
  fi
  if ! dry && ! curl -sS --max-time 10 -o /dev/null https://github.com 2>>"$LOG"; then die "No internet connection (couldn't reach github.com)."; fi
  if ! dry && [ -t 0 ]; then
    note "Your Mac password, once, so installs don't stop to ask later:"
    sudo -v || die "Need your password to install apps."
    ( while true; do sudo -n true 2>/dev/null; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) &
  fi
}

# 2 ------------------------------------------------------------------- updates
step_updates() {
  local list
  if dry; then note "would check for macOS updates"; return 0; fi
  note "Checking for macOS updates (this Mac has been off a while)…"
  list=$(softwareupdate --list 2>&1)
  echo "$list" >>"$LOG"
  if ! printf '%s' "$list" | grep -q '^\* Label:'; then ok "macOS is up to date"; return 0; fi
  printf '%s\n' "$list" | sed -n 's/^\* Label: /   - /p'
  if ask_yn "Install them now? The Mac restarts; afterwards run the same command again." y; then
    mark_done updates
    sudo softwareupdate --install --all --restart
    exit 0
  fi
  rep skipped "macOS updates not installed; run Software Update when it suits you"
}

# 3 --------------------------------------------------------------- foundations
step_foundations() {
  if ! xcode-select -p >/dev/null 2>&1; then
    note "Installing Apple's command line developer tools. Click Install in the dialog."
    run xcode-select --install
    if ! dry; then until xcode-select -p >/dev/null 2>&1; do sleep 10; done; fi
  fi
  ok "Command line developer tools"
  if ! find_brew; then
    note "Installing Homebrew…"
    if dry; then note "would run the official Homebrew installer"; BREW=/usr/local/bin/brew
    else NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" >>"$LOG" 2>&1 || die "Homebrew install failed; see $LOG"
      find_brew || die "Homebrew installed but not found"; fi
  fi
  dry || eval "$("$BREW" shellenv)"
  ok "Homebrew"
  if ! have mise && [ ! -x "$HOME/.local/bin/mise" ]; then
    note "Installing mise (prebuilt dev tools)…"
    if dry; then note "would run the official mise installer"; else curl -fsSL https://mise.run | sh >>"$LOG" 2>&1 || die "mise install failed; see $LOG"; fi
  fi
  export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH"
  ok "mise"
  quietly mise use -g gh@latest node@lts || warn "couldn't install gh or node through mise"
  quietly mise exec -- npm install -g @bitwarden/cli || warn "couldn't install the Bitwarden CLI"
  ok "GitHub CLI, Node.js, Bitwarden CLI"
}

# 4 -------------------------------------------------------------------- github
step_github() {
  local repo
  if ! dry && mise exec -- gh auth status >/dev/null 2>&1; then ok "Already signed in to GitHub"
  else
    note "Sign in to GitHub in the browser that opens."
    run mise exec -- gh auth login --web --git-protocol https --scopes admin:public_key || die "GitHub sign-in didn't finish"
  fi
  quietly mise exec -- gh auth setup-git
  if [ -n "$(answer PROFILE_DIR)" ]; then ok "Using the profile at $(tl "$PROFILE")"
  elif [ -d "$PROFILE/.git" ]; then
    quietly git -C "$PROFILE" pull --ff-only && ok "Profile updated (~/basestation-profile)"
  else
    repo=$(answer PROFILE_REPO)
    [ -n "$repo" ] || die "Which profile? Run again with --profile OWNER/basestation-profile"
    run mise exec -- gh repo clone "$repo" "$PROFILE" -- --quiet || die "Couldn't fetch $repo"
    ok "Profile fetched to ~/basestation-profile"
  fi
  if ! dry && [ ! -f "$PROFILE/REVIEW.md" ]; then die "The profile has no REVIEW.md yet. Curate a capture first (curate.sh)."; fi
}

# 5 ------------------------------------------------------------------- ssh-key
step_ssh_key() {
  local key="$HOME/.ssh/id_ed25519" title
  title="$(scutil --get ComputerName 2>/dev/null || hostname) (basestation $(date +%Y-%m))"
  if [ -f "$key" ]; then ok "This Mac already has an SSH key"
  else
    note "Creating a new SSH key for this Mac (the old Mac's key stays on the old Mac)."
    note "Pick a passphrase; macOS remembers it in your Keychain."
    run mkdir -p "$HOME/.ssh"; run chmod 700 "$HOME/.ssh"
    run ssh-keygen -t ed25519 -C "$title" -f "$key" || { rep needs-you "SSH key not created"; return 0; }
    run ssh-add --apple-use-keychain "$key"
  fi
  if dry || ! mise exec -- gh ssh-key list 2>/dev/null | grep -qF "$(awk '{print $2}' "$key.pub" 2>/dev/null)"; then
    run mise exec -- gh ssh-key add "$key.pub" --title "$title" && ok "Key added to GitHub as \"$title\""
  else ok "Key is already on GitHub"; fi
}

# 6 ------------------------------------------------------------------- secrets
BW() { mise exec -- bw "$@"; }
step_secrets() {
  local names status notes missing n v item_json pw
  names="$PROFILE/secrets.txt"
  if [ ! -s "$names" ]; then ok "Your profile lists no secrets"; return 0; fi
  if dry; then note "would unlock Bitwarden and load: $(tr '\n' ' ' <"$names")"; return 0; fi
  status=$(BW status 2>/dev/null | perl -MJSON::PP -e 'local $/; print eval { decode_json(<STDIN>)->{status} } // "unknown"')
  if [ "$status" = unauthenticated ]; then
    note "Log in to Bitwarden (email, master password, then your two-step code if you use one):"
    BW login >/dev/null || { rep needs-you "Bitwarden login didn't finish; secrets not loaded"; return 0; }
  fi
  printf '   Bitwarden master password (hidden): '; read -r -s pw; echo
  BW_SESSION=$(BW_PASSWORD="$pw" BW unlock --passwordenv BW_PASSWORD --raw 2>>"$LOG"); pw=""
  [ -n "$BW_SESSION" ] || { rep needs-you "Bitwarden didn't unlock; secrets not loaded. Run: restore.sh --only secrets"; return 0; }
  export BW_SESSION
  BW sync >/dev/null 2>&1
  item_json=$(BW get item basestation-env 2>/dev/null)
  notes=$(printf '%s' "$item_json" | perl -MJSON::PP -e 'local $/; my $d = eval { decode_json(<STDIN>) }; print $d->{notes} // "" if $d')

  missing=""
  while read -r n; do printf '%s\n' "$notes" | grep -q "^$n=" || missing="$missing $n"; done <"$names"
  if [ -n "$missing" ]; then
    note "Bitwarden doesn't have these yet:$missing"
    note "Paste each value (typing is hidden). Leave one empty to skip it. They go straight to Bitwarden."
    for n in $missing; do
      printf '   %s: ' "$n"; read -r -s v; echo
      [ -n "$v" ] && notes="${notes:+$notes
}$n=$v"
    done
    if [ -n "$item_json" ]; then
      printf '%s' "$item_json" | NOTES="$notes" perl -MJSON::PP -e 'local $/; my $d = decode_json(<STDIN>); $d->{notes} = $ENV{NOTES}; print encode_json($d)' |
        BW encode | BW edit item "$(printf '%s' "$item_json" | perl -MJSON::PP -e 'local $/; print decode_json(<STDIN>)->{id}')" >/dev/null
    else
      NOTES="$notes" perl -MJSON::PP -e 'print encode_json({type => 2, name => "basestation-env", notes => $ENV{NOTES}, secureNote => {type => 0}})' |
        BW encode | BW create item >/dev/null
    fi && ok "Saved to Bitwarden as \"basestation-env\""
  fi

  mkdir -p "$(dirname "$SECRETS_FILE")"; ( umask 077; : >"$SECRETS_FILE" )
  printf '%s\n' "$notes" | while IFS= read -r line; do
    case "$line" in *=*) ;; *) continue ;; esac
    n=${line%%=*}; v=${line#*=}
    printf "export %s='%s'\n" "$n" "$(printf '%s' "$v" | sed "s/'/'\\\\''/g")"
  done >>"$SECRETS_FILE"
  chmod 600 "$SECRETS_FILE"
  ok "$(grep -c '^export' "$SECRETS_FILE") secrets written to ~/.config/basestation/secrets.env (only you can read it)"
  while read -r n; do grep -q "^export $n=" "$SECRETS_FILE" || rep needs-you "Secret $n has no value yet; add it to the Bitwarden note basestation-env and rerun: restore.sh --only secrets"; done <"$names"
}

# 7 ----------------------------------------------------------------- questions
CTL="$ROOT/ssh-old-mac"
old_ssh() { ssh -o ControlPath="$CTL" -o BatchMode=yes "$(answer OLD_USER)@$(answer OLD_HOST)" "$@"; }
step_questions() {
  local pol folder size host user
  if [ -f "$PROFILE/files.conf" ] && grep -q "^ask$TAB" "$PROFILE/files.conf"; then
    note "Bring these folders from the old Mac?"
    grep "^ask$TAB" "$PROFILE/files.conf" | while IFS="$TAB" read -r pol folder size; do
      if ask_yn "$folder ($size)" n <"$TTY"; then remember "FOLDER_$(echo "$folder" | tr -c 'A-Za-z0-9\n' '_')" copy
      else remember "FOLDER_$(echo "$folder" | tr -c 'A-Za-z0-9\n' '_')" skip; fi
    done
  fi
  host=$(answer OLD_HOST); [ -n "$host" ] || host=$(pconf OLD_MAC_HOST)
  user=$(answer OLD_USER); [ -n "$user" ] || user=$(pconf OLD_MAC_USER)
  if [ -n "$host" ] && ask_yn "Copy your files from the old Mac ($host) during this run?" y; then
    note "On the old Mac: System Settings → General → Sharing → turn on Remote Login."
    pause "Press Enter when it's on."
    remember OLD_HOST "$host"; remember OLD_USER "$user"
    note "Connecting to $user@$host. Type your OLD Mac's password once; it's not stored."
    if dry || ssh -o ControlMaster=yes -o ControlPath="$CTL" -o ControlPersist=4h -o ConnectTimeout=15 -fN "$user@$host"; then
      ok "Connected to the old Mac (stays connected for 4 hours)"; remember COPY_FILES yes
    else
      warn "Couldn't connect to $host"; remember COPY_FILES no
      rep needs-you "Files not copied: couldn't reach $host. Fix OLD_MAC_HOST in profile.conf, then run: restore.sh --only files"
    fi
  else remember COPY_FILES no; fi
  say ""
  say "   ${BOLD}${GRN}That's everything I need from you for a while.${RST}"
  say "   ${BOLD}After the App Store step, leave the Mac plugged in and awake.${RST}"
}

# 8 ----------------------------------------------------------------- app-store
step_app_store() {
  local f="$PROFILE/apps/app-store.tsv" id name
  [ -f "$f" ] && [ "$(wc -l <"$f")" -gt 1 ] || { ok "No App Store apps"; return 0; }
  note "Sign in to the App Store first if it asks. For each app: click Get, then come back here."
  tail -n +2 "$f" | while IFS="$TAB" read -r id name; do
    [ -d "/Applications/$name.app" ] && { ok "$name (already installed)"; continue; }
    run open "macappstore://apps.apple.com/app/id$id"
    pause "$name: click Get in the App Store, then press Enter" <"$TTY"
  done
}

# 9-10 ---------------------------------------------------------------- apps
step_essentials() { install_list "$PROFILE/apps/essentials.txt"; }
step_apps() {
  local t
  for t in $(tokens "$PROFILE/apps/taps.txt"); do quietly "$BREW" tap "$t"; done
  install_list "$PROFILE/apps/casks.txt"
}
install_list() {
  local f="$1" tok
  [ -f "$f" ] || { ok "Nothing listed"; return 0; }
  for tok in $(tokens "$f"); do cask_install "$tok" "$(app_name "$tok" "$f")"; done
}

# 11 --------------------------------------------------------------------- tools
step_tools() {
  local f t remote dest
  if [ -f "$PROFILE/tools/mise.toml" ]; then
    run mkdir -p "$HOME/.config/mise"
    link_into_place "$PROFILE/tools/mise.toml" "$HOME/.config/mise/config.toml"
    quietly mise trust "$HOME/.config/mise/config.toml"
    note "Installing dev tools (prebuilt)…"
    if quietly mise install --yes; then ok "$(grep -c ' = ' "$PROFILE/tools/mise.toml") tools: $(sed -n 's/ = .*//p' "$PROFILE/tools/mise.toml" | tr '\n' ' ')"
    else warn "some tools failed"; rep needs-you "Some mise tools didn't install; run: mise install"; fi
  fi
  if [ -s "$PROFILE/tools/npm-global.txt" ]; then
    # shellcheck disable=SC2046
    quietly mise exec -- npm install -g $(tokens "$PROFILE/tools/npm-global.txt") && ok "npm packages: $(tokens "$PROFILE/tools/npm-global.txt" | tr '\n' ' ')"
  fi
  for t in $(tokens "$PROFILE/tools/uv-tools.txt"); do quietly mise exec -- uv tool install "$t" && ok "$t (Python tool)"; done
  for f in $(tokens "$PROFILE/tools/brew-formulae.txt"); do
    if ! dry && "$BREW" list --formula "$f" >/dev/null 2>&1; then ok "$f (already installed)"; continue; fi
    if dry || bottled "$f"; then quietly "$BREW" install "$f" && ok "$f"
    else warn "$f would compile from source; skipped"; rep needs-you "$f: no prebuilt version for this Mac, so it was skipped to avoid a long compile. If you need it: brew install $f"; fi
  done
  if [ -f "$PROFILE/tools/oh-my-zsh-custom.tsv" ] || grep -qs oh-my-zsh "$PROFILE/dotfiles/.zshrc"; then
    if [ ! -d "$HOME/.oh-my-zsh" ]; then
      if dry; then note "would install Oh My Zsh (keeping your .zshrc)"
      else RUNZSH=no CHSH=no KEEP_ZSHRC=yes sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended >>"$LOG" 2>&1 && ok "Oh My Zsh"; fi
    fi
    [ -f "$PROFILE/tools/oh-my-zsh-custom.tsv" ] && tr '\t' "$US" <"$PROFILE/tools/oh-my-zsh-custom.tsv" | while IFS="$US" read -r t remote; do
      dest="$HOME/.oh-my-zsh/custom/$t"
      [ -d "$dest" ] || { [ -n "$remote" ] && quietly git clone --depth 1 "$remote" "$dest" </dev/null && ok "Oh My Zsh: $t"; }
    done
  fi
}

# 12 ------------------------------------------------------------------ dotfiles
link_into_place() {  # link_into_place PROFILE-FILE TARGET: symlink, backing up what's there
  local src="$1" dest="$2"
  [ -L "$dest" ] && [ "$(readlink "$dest")" = "$src" ] && return 0
  backup "$dest"
  if dry; then printf '   %swould link:%s %s → profile\n' "$DIM" "$RST" "$(tl "$dest")"; return 0; fi
  mkdir -p "$(dirname "$dest")" && ln -s "$src" "$dest"
}
step_dotfiles() {
  local d="$PROFILE/dotfiles" rel n=0 c=0
  [ -d "$d" ] || { ok "No config files in the profile"; return 0; }
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    if grep -q '__REDACTED__' "$d/$rel"; then install_file "$d/$rel" "$HOME/$rel"; c=$((c + 1))   # copy + fill secrets
    else link_into_place "$d/$rel" "$HOME/$rel"; n=$((n + 1)); fi
  done <<EOF
$(cd "$d" && find . -type f | sed 's|^\./||' | sort)
EOF
  if [ -e "$HOME/.ssh/config" ] && ! grep -qi 'UseKeychain' "$HOME/.ssh/config" 2>/dev/null; then
    if dry; then note "would add UseKeychain to ~/.ssh/config"
    else printf '\nHost *\n  UseKeychain yes\n  AddKeysToAgent yes\n  IdentityFile ~/.ssh/id_ed25519\n' >>"$HOME/.ssh/config"
      rep "done" "Added UseKeychain to .ssh/config so your key unlocks after a restart (commit it in ~/basestation-profile)"; fi
  fi
  [ -d "$HOME/.ssh" ] && run chmod 700 "$HOME/.ssh"
  ok "$n config files linked to ~/basestation-profile (edit there, commit to keep), $c copied with secrets filled in"
}

# 13 ------------------------------------------------------------------- editors
EDITOR_MAP='vscode|Code|Visual Studio Code.app|code
cursor|Cursor|Cursor.app|cursor
windsurf|Windsurf|Windsurf.app|windsurf
vscodium|VSCodium|VSCodium.app|codium
kiro|Kiro|Kiro.app|kiro
antigravity|Antigravity|Antigravity.app|antigravity'
step_editors() {
  local key dir appname cli user src f id n
  printf '%s\n' "$EDITOR_MAP" | while IFS='|' read -r key dir appname cli; do
    src="$PROFILE/editors/$key"; [ -d "$src" ] || continue
    user="$HOME/Library/Application Support/$dir/User"
    for f in settings.json keybindings.json tasks.json mcp.json; do install_file "$src/$f" "$user/$f"; done
    install_tree "$src/snippets" "$user/snippets"
    install_tree "$src/profiles" "$user/profiles"
    n=0
    if [ -f "$src/extensions.txt" ]; then
      cli="/Applications/$appname/Contents/Resources/app/bin/$cli"
      if [ -x "$cli" ] || dry; then
        while read -r id; do [ -n "$id" ] && quietly "$cli" --install-extension "$id" </dev/null && n=$((n + 1)); done <"$src/extensions.txt"
      else rep needs-you "${appname%.app} isn't installed, so its extensions weren't added; rerun: restore.sh --only editors"; fi
    fi
    ok "${appname%.app}: settings and $n extensions"
  done
  [ -d "$PROFILE/editors/sublime" ] && install_tree "$PROFILE/editors/sublime" "$HOME/Library/Application Support/Sublime Text/Packages/User" && ok "Sublime Text"
  return 0
}

# 14 ------------------------------------------------------------------ ai-tools
step_ai_tools() {
  local a="$PROFILE/ai" sub name json
  [ -d "$a" ] || { ok "No AI tools in the profile"; return 0; }
  CLAUDE_BIN=$(command -v claude 2>/dev/null || echo "$HOME/.local/bin/claude")
  if [ -d "$a/claude-code" ]; then
    if ! have claude && [ ! -x "$HOME/.local/bin/claude" ]; then
      note "Installing Claude Code…"
      if dry; then note "would run the official Claude Code installer"; else curl -fsSL https://claude.ai/install.sh | bash >>"$LOG" 2>&1 || rep needs-you "Claude Code didn't install; see https://claude.ai/code"; fi
    fi
    for f in settings.json CLAUDE.md keybindings.json; do install_file "$a/claude-code/$f" "$HOME/.claude/$f"; done
    for f in "$a"/claude-code/*.sh "$a"/claude-code/*.py "$a"/claude-code/*.js; do [ -f "$f" ] && install_file "$f" "$HOME/.claude/$(basename "$f")"; done
    for sub in commands agents skills output-styles hooks; do install_tree "$a/claude-code/$sub" "$HOME/.claude/$sub"; done
    if [ -f "$a/claude-code/mcp-servers.json" ]; then
      cp "$a/claude-code/mcp-servers.json" "$ROOT/mcp.json" 2>/dev/null
      dry || fill_secrets "$ROOT/mcp.json" >/dev/null
      perl -MJSON::PP -e 'local $/; my $d = decode_json(<STDIN>); my $u = $d->{user} || {};
        for my $n (sort keys %$u) { print "$n\t", JSON::PP->new->canonical->encode($u->{$n}), "\n" }' <"$ROOT/mcp.json" 2>/dev/null |
      while IFS="$TAB" read -r name json; do
        case "$json" in *__REDACTED__*) rep needs-you "MCP server $name needs a secret; add it with: claude mcp add-json -s user $name '…'"; continue ;; esac
        quietly "$CLAUDE_BIN" mcp add-json -s user "$name" "$json" </dev/null && ok "MCP server: $name"
      done
      rm -f "$ROOT/mcp.json"
      grep -q '"projects"' "$a/claude-code/mcp-servers.json" && rep needs-you "Some MCP servers were set per project; see ai/claude-code/mcp-servers.json in your profile"
    fi
    [ -f "$a/claude-code/plugins/installed_plugins.json" ] && rep needs-you "Reinstall your Claude Code plugins (/plugin in Claude Code); the list is in ai/claude-code/plugins/installed_plugins.json"
    ok "Claude Code: settings, CLAUDE.md, commands, agents, skills"
  fi
  [ -d "$a/codex" ]    && { install_file "$a/codex/config.toml" "$HOME/.codex/config.toml"; install_file "$a/codex/AGENTS.md" "$HOME/.codex/AGENTS.md"; install_tree "$a/codex/prompts" "$HOME/.codex/prompts"; ok "Codex CLI config"; }
  [ -d "$a/gemini" ]   && { install_file "$a/gemini/settings.json" "$HOME/.gemini/settings.json"; install_file "$a/gemini/GEMINI.md" "$HOME/.gemini/GEMINI.md"; install_tree "$a/gemini/commands" "$HOME/.gemini/commands"; ok "Gemini CLI config"; }
  [ -d "$a/cursor" ]   && { install_file "$a/cursor/mcp.json" "$HOME/.cursor/mcp.json"; install_tree "$a/cursor/rules" "$HOME/.cursor/rules"; ok "Cursor MCP servers and rules"; }
  [ -d "$a/windsurf" ] && { install_file "$a/windsurf/mcp_config.json" "$HOME/.codeium/windsurf/mcp_config.json"; install_file "$a/windsurf/global_rules.md" "$HOME/.codeium/windsurf/memories/global_rules.md"; ok "Windsurf MCP servers and rules"; }
  [ -d "$a/continue" ] && { install_tree "$a/continue" "$HOME/.continue"; ok "Continue config"; }
  return 0
}

# 15 --------------------------------------------------------------------- macos
step_macos() {
  local f="$PROFILE/macos/settings.tsv" dom key typ val flag n=0 old_home app
  old_home="/Users/$(pconf OLD_MAC_USER)"
  if [ -f "$f" ]; then
    dry || defaults export com.apple.dock "$BACKUP-dock.plist" 2>/dev/null
    tail -n +2 "$f" | tr '\t' "$US" | while IFS="$US" read -r dom key typ val; do
      case "$typ" in
        boolean) flag=-bool; [ "$val" = 1 ] && val=true || val=false ;;
        integer) flag=-int ;; float) flag=-float ;; string) flag=-string ;;
        *) continue ;;
      esac
      case "$val" in "$old_home"*) val="$HOME${val#"$old_home"}"; dry || mkdir -p "$val" 2>/dev/null ;; esac
      quietly defaults write "$dom" "$key" "$flag" "$val"
    done
    n=$(($(wc -l <"$f") - 1))
  fi
  if [ -s "$PROFILE/macos/dock-apps.txt" ]; then
    quietly defaults write com.apple.dock persistent-apps -array
    while IFS= read -r app; do
      app=${app/#$old_home/$HOME}
      # Apple's own apps moved to /System/Applications in newer macOS.
      case "$app" in /System/*) ;; *) [ ! -d "$app" ] && [ -d "/System$app" ] && app="/System$app" ;; esac
      [ -d "$app" ] || dry || continue
      quietly defaults write com.apple.dock persistent-apps -array-add \
        "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>$app</string><key>_CFURLStringType</key><integer>0</integer></dict></dict></dict>"
    done <"$PROFILE/macos/dock-apps.txt"
    ok "Dock rebuilt with $(wc -l <"$PROFILE/macos/dock-apps.txt" | tr -d ' ') apps in your order"
  fi
  if [ -d "$PROFILE/macos/app-prefs" ]; then
    for p in "$PROFILE"/macos/app-prefs/*.plist; do
      dom=$(basename "$p" .plist)
      dry || defaults export "$dom" "$BACKUP-$dom.plist" 2>/dev/null
      quietly defaults import "$dom" "$p"
    done
    ok "Preferences for $(find "$PROFILE/macos/app-prefs" -name '*.plist' | wc -l | tr -d ' ') utility apps"
  fi
  install_tree "$PROFILE/macos/iterm2-dynamic-profiles" "$HOME/Library/Application Support/iTerm2/DynamicProfiles"
  for app in Dock Finder SystemUIServer; do quietly killall "$app"; done
  ok "$n macOS settings applied"
}

# 16 --------------------------------------------------------------------- repos
step_repos() {
  local f="$PROFILE/repos.tsv" st path remote dest n=0
  [ -f "$f" ] || { ok "No repos in the profile"; return 0; }
  while IFS="$US" read -r st path remote _rest; do
    dest="$HOME/${path#\~/}"
    [ -n "$path" ] || continue
    case "$remote" in http*|git@*|ssh://*) ;; *) [ "$st" != safe ] && rep needs-you "$path has no online copy; it exists only on the old Mac"; continue ;; esac
    [ -n "$path" ] || continue
    if [ -d "$dest/.git" ]; then continue; fi
    if quietly git clone "$remote" "$dest" </dev/null; then n=$((n + 1)); else rep needs-you "Couldn't clone $remote into $path"; fi
    [ "$st" != safe ] && rep needs-you "$path had work on the old Mac that wasn't on GitHub (status: $st). Push it there, then git pull here."
  done <<EOF
$(tail -n +2 "$f" | tr '\t' "$US")
EOF
  ok "$n repos cloned"
}

# 17 --------------------------------------------------------------------- files
EXCLUDES='node_modules
.venv
__pycache__
.DS_Store
.Trash
.cache
.next
.turbo
.parcel-cache
*.photoslibrary'
step_files() {
  local conf="$PROFILE/files.conf" pol folder size dest key src ex exf left
  [ "$(answer COPY_FILES)" = yes ] || { ok "Not copying files this run (run --only questions, then --only files, to start)"; return 0; }
  [ -f "$conf" ] || { ok "No folders listed in files.conf"; return 0; }
  if ! dry && ! old_ssh true 2>/dev/null; then
    note "The connection to the old Mac closed. Reconnecting (old Mac's password):"
    ssh -o ControlMaster=yes -o ControlPath="$CTL" -o ControlPersist=4h -fN "$(answer OLD_USER)@$(answer OLD_HOST)" <"$TTY" ||
      { rep needs-you "Files not copied: lost the connection to the old Mac. Run: restore.sh --only files"; return 0; }
  fi
  ex="$ROOT/rsync-excludes"
  dry || { printf '%s\n' "$EXCLUDES" >"$ex"; printf '%s\n' "$EXCLUDES" | grep -v photoslibrary >"$ex-bundle"; }
  grep -v '^#' "$conf" | while IFS="$TAB" read -r pol folder size; do
    key="FOLDER_$(echo "$folder" | tr -c 'A-Za-z0-9\n' '_')"
    [ "$pol" = ask ] && pol=$(answer "$key")
    case "$pol" in
      copy)    dest="$HOME/$folder" ;;
      archive) dest="$HOME/$folder/From old Mac" ;;
      *)       continue ;;
    esac
    src="$(answer OLD_USER)@$(answer OLD_HOST):$(printf '%s' "$folder" | sed 's/ /\\ /g')"
    exf="$ex"
    case "$folder" in
      *.photoslibrary) dest="$(dirname "$HOME/$folder")/"; exf="$ex-bundle" ;;   # copy the bundle as a whole
      *) src="$src/"; dest="$dest/" ;;
    esac
    note "Copying $folder ($size)…"
    run mkdir -p "$dest"
    if dry; then quietly rsync -a --exclude-from="$exf" -e "ssh -o ControlPath=$CTL" "$src" "$dest"; note "would then verify with a checksum pass"; continue; fi
    if quietly rsync -a --exclude-from="$exf" -e "ssh -o ControlPath=$CTL" "$src" "$dest" </dev/null; then
      # Verify: a checksum dry run should find nothing left to copy.
      left=0
      dry || left=$(rsync -a -n -c -v --exclude-from="$exf" -e "ssh -o ControlPath=$CTL" "$src" "$dest" </dev/null 2>>"$LOG" |
        grep -v -e '^receiving' -e '^building' -e '^sent ' -e '^total size' -e '^$' -e '/$' | wc -l | tr -d ' ')
      if [ "${left:-0}" = 0 ]; then ok "$folder copied and verified"; rep "done" "$folder copied and verified"
      else warn "$folder: $left files differ after copying"; rep needs-you "$folder: $left files didn't verify; run: restore.sh --only files"; fi
    else rep needs-you "$folder didn't copy completely; run: restore.sh --only files"; fi
  done
}

# 18 ----------------------------------------------------------------- checklist
step_checklist() {
  local f _order app what name done_list="$ROOT/logins-done" c
  if [ -f "$PROFILE/apps/download-yourself.tsv" ] && [ "$(wc -l <"$PROFILE/apps/download-yourself.tsv")" -gt 1 ]; then
    say "   ${BOLD}Apps to download yourself${RST} (no Homebrew version):"
    tail -n +2 "$PROFILE/apps/download-yourself.tsv" | cut -f1 | sed 's/^/     - /'
    pause "Press Enter when you've noted these down"
  fi
  if [ -f "$PROFILE/macos/default-apps.tsv" ]; then
    c=$(awk -F'\t' '$1 == "https" {print $2}' "$PROFILE/macos/default-apps.tsv")
    [ -n "$c" ] && { note "Set your default browser (was: $c): System Settings → Desktop & Dock → Default web browser"; run open "x-apple.systempreferences:com.apple.Desktop-Settings.extension"; pause "Press Enter when done"; }
  fi
  note "Apps like Rectangle or Raycast ask for Accessibility or Screen Recording permission the first time they open. Allow it in System Settings → Privacy & Security."
  f="$PROFILE/logins.tsv"
  [ -f "$f" ] || return 0
  say ""; say "   ${BOLD}Sign-ins, in order.${RST} Enter = done · s = skip · q = stop for now (progress is saved)"
  dry || touch "$done_list"
  tail -n +2 "$f" | while IFS="$TAB" read -r _order app what; do
    grep -qxF "$app" "$done_list" 2>/dev/null && continue
    name=$(app_name "$app" "$PROFILE/apps/essentials.txt"); [ -n "$name" ] || name=$(app_name "$app" "$PROFILE/apps/casks.txt"); [ -n "$name" ] || name="$app"
    if [ "$app" = "Apple ID" ]; then run open "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings"
    elif [ -d "/Applications/$name.app" ]; then run open -a "$name"
    elif ! dry; then continue; fi
    if dry || [ ! -t 0 ]; then note "$name: $what"; continue; fi
    printf '   → %s%s%s: %s ' "$BOLD" "$name" "$RST" "$what"; read -r c <"$TTY"
    case "$c" in q|Q) note "Stopped. Run --only checklist to continue."; break ;; s|S) ;; *) echo "$app" >>"$done_list" ;; esac
  done
}

# 19 -------------------------------------------------------------------- report
step_report() {
  local out="$ROOT/REPORT.md" started mins
  started=$(answer STARTED); mins=$(( ( $(date +%s) - ${started:-$(date +%s)} ) / 60 ))
  {
    echo "# basestation report"
    echo
    echo "$(date '+%-d %b %Y, %H:%M'). Started $mins minutes ago (including breaks and restarts)."
    echo
    echo "## Steps"
    echo
    printf '%s\n' "$STEPS" | while IFS='|' read -r id title _who; do
      if is_done "$id"; then echo "- ✓ $title"; else echo "- · $title (not run)"; fi
    done
    echo
    if [ -f "$REPORT" ] && grep -q '^needs-you' "$REPORT"; then
      echo "## Needs you"
      echo
      grep '^needs-you' "$REPORT" | cut -f3 | sort -u | sed 's/^/- /'
      echo
    fi
    if [ -f "$REPORT" ] && grep -q '^skipped' "$REPORT"; then
      echo "## Skipped"
      echo
      grep '^skipped' "$REPORT" | cut -f3 | sed 's/^/- /'
      echo
    fi
    echo "Things that were replaced are in \`~/.basestation/backup/\`. Run \`restore.sh --doctor\` any time to check this Mac against your profile."
  } >"$out.tmp"
  if dry; then note "would write ~/.basestation/REPORT.md"; rm -f "$out.tmp"; return 0; fi
  mv "$out.tmp" "$out"
  say ""; sed -n '/^## Needs you/,$p' "$out" | sed 's/^/   /'
  ok "Full report: ~/.basestation/REPORT.md"
}

# -------------------------------------------------------------------- doctor
doctor() {
  local tok f good=0 bad=0
  check() { if eval "$2" >/dev/null 2>&1; then printf '   %s✓%s %s\n' "$GRN" "$RST" "$1"; good=$((good + 1)); else printf '   %s✗%s %s\n' "$RED" "$RST" "$1"; bad=$((bad + 1)); fi; }
  find_brew
  say "${BOLD}basestation doctor${RST}: this Mac against ~/basestation-profile"
  for f in essentials.txt casks.txt; do
    for tok in $(tokens "$PROFILE/apps/$f"); do
      local name; name=$(app_name "$tok" "$PROFILE/apps/$f")
      check "app: ${name:-$tok}" "[ -d \"/Applications/$name.app\" ] || \"$BREW\" list --cask $tok"
    done
  done
  [ -f "$PROFILE/tools/mise.toml" ] && check "dev tools installed (mise)" "have mise && ! mise ls --missing 2>/dev/null | grep -q ."
  if [ -d "$PROFILE/dotfiles" ]; then
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      grep -q __REDACTED__ "$PROFILE/dotfiles/$rel" && continue
      check "~/$rel linked to profile" "[ \"\$(readlink \"$HOME/$rel\")\" = \"$PROFILE/dotfiles/$rel\" ]"
    done <<EOF
$(cd "$PROFILE/dotfiles" && find . -type f | sed 's|^\./||' | sort)
EOF
  fi
  [ -s "$PROFILE/secrets.txt" ] && while read -r n; do check "secret $n loaded" "grep -q '^export $n=' \"$SECRETS_FILE\""; done <"$PROFILE/secrets.txt"
  check "SSH key on this Mac" "[ -f \"$HOME/.ssh/id_ed25519\" ]"
  say ""; say "   $good fine, $bad to look at."
}

# ---------------------------------------------------------------------- main --

[ -n "$BASH_VERSION" ] || die "Run this with bash: bash restore.sh"
if [ "$(uname -s)" != "Darwin" ] && [ -z "${BASESTATION_ALLOW_ANY_OS:-}" ]; then die "This is for macOS."; fi
mkdir -p "$ROOT/logs" "$ROOT/backup"
if dry; then
  DRY_ANSWERS=$(mktemp "${TMPDIR:-/tmp}/basestation-answers.XXXXXX")
  [ -f "$ANSWERS" ] && cp "$ANSWERS" "$DRY_ANSWERS"
  ANSWERS="$DRY_ANSWERS"; trap 'rm -f "$DRY_ANSWERS"' EXIT
fi
LOG="$ROOT/logs/restore-$STAMP.log"
echo "basestation restore $VERSION, $(date)" >"$LOG"

if [ -n "$PROFILE_ARG" ]; then
  if [ -d "$PROFILE_ARG" ]; then PROFILE=$(cd "$PROFILE_ARG" && pwd); remember PROFILE_DIR "$PROFILE"
  else remember PROFILE_REPO "$PROFILE_ARG"; fi
fi
[ -n "$(answer PROFILE_DIR)" ] && PROFILE=$(answer PROFILE_DIR)
[ -n "$(answer STARTED)" ] || remember STARTED "$(date +%s)"
find_brew && { dry || eval "$("$BREW" shellenv)"; }
export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH"

if [ "$MODE" = list ]; then
  printf '%s\n' "$STEPS" | while IFS='|' read -r id title who; do
    if is_done "$id"; then s="${GRN}done${RST}"; else s="${DIM}to do${RST}"; fi
    printf '  %-12s %-50s %-5s %s\n' "$id" "$title" "$who" "$s"
  done
  exit 0
fi
if [ "$MODE" = doctor ]; then doctor; exit 0; fi

say "${BOLD}basestation restore $VERSION${RST}$( dry && printf ' %s(dry run: nothing will change)%s' "$YEL" "$RST")"
[ -n "$ONLY" ] && { printf '%s\n' "$STEPS" | grep -q "^$ONLY|" || die "No step called $ONLY (see --list)"; }

printf '%s\n' "$STEPS" >"$ROOT/steps.tmp"
WALKAWAY=0
while IFS='|' read -r id title who; do
  if [ -n "$ONLY" ] && [ "$id" != "$ONLY" ] && [ "$id" != preflight ]; then continue; fi
  if [ -z "$ONLY" ] && is_done "$id" && [ "$id" != preflight ] && [ "$id" != report ]; then
    printf '%s✓ %s%s\n' "$DIM" "$title" "$RST"; continue
  fi
  if [ "$who" = auto ] && [ "$WALKAWAY" = 0 ] && [ "$id" = essentials ]; then
    say ""; say "${BOLD}${GRN}☕ You can walk away now.${RST} The next steps run on their own (30–90 minutes)."; WALKAWAY=1
  fi
  STEP="$id"
  printf '\n%s→ %s%s%s\n' "$BOLD" "$title" "$RST" "$( [ "$who" = you ] && printf ' %s(needs you)%s' "$YEL" "$RST")"
  echo "== $id" >>"$LOG"
  rep_reset "$id"
  fn="step_$(echo "$id" | tr '-' '_')"
  if "$fn" <"$TTY"; then
    [ "$id" = preflight ] || [ "$id" = report ] || mark_done "$id"
  else
    warn "$title didn't finish; rerun to try again"
    rep needs-you "$title didn't finish; run: restore.sh --only $id"
  fi
done <"$ROOT/steps.tmp"
rm -f "$ROOT/steps.tmp"
