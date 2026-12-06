#!/bin/bash
#
# basestation curate: turn a raw capture into a profile you can review.
#
# It applies the rules in DECISIONS.md: leave behind apps you haven't opened in
# a year, drop apps the new Mac can't run, install essentials first, prefer
# prebuilt tools, keep secrets out. Then it writes REVIEW.md, the plan in plain
# English. Nothing is installed here; restore.sh does that after you've read it.
#
# Your own calls go in <profile>/overrides.txt and win over every rule:
#   keep: Figma          # keep an app the rules would leave behind
#   drop: Zoom           # leave an app behind
#   folder: Movies copy  # copy | archive | skip | ask
#
# Usage:
#   bash curate.sh CAPTURE_DIR PROFILE_DIR --target intel|apple-silicon [--unused-days 365]
#
# Rerun it any time; it rewrites the generated files and keeps overrides.txt.

VERSION="0.2.0"
# shellcheck disable=SC2088  # "~/" in output is a display path

die() { printf '✗ %s\n' "$*" >&2; exit 1; }
TAB=$(printf '\t')
US=$'\037'   # field separator for reading TSVs: unlike a tab, it doesn't merge empty columns

CAP=""; PROF=""; TARGET=""; UNUSED_DAYS=365
while [ $# -gt 0 ]; do
  case "$1" in
    --target) TARGET="${2:-}"; shift ;;
    --unused-days) UNUSED_DAYS="${2:-365}"; shift ;;
    -h|--help) sed -n '3,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "Unknown option: $1" ;;
    *) if [ -z "$CAP" ]; then CAP="$1"; elif [ -z "$PROF" ]; then PROF="$1"; else die "Too many arguments"; fi ;;
  esac
  shift
done
[ -n "$CAP" ] && [ -n "$PROF" ] || die "Usage: bash curate.sh CAPTURE_DIR PROFILE_DIR --target intel|apple-silicon"
case "$TARGET" in intel|apple-silicon) ;; *) die "--target must be intel or apple-silicon (the NEW Mac's processor)" ;; esac
[ -f "$CAP/system.txt" ] || die "$CAP doesn't look like a capture (no system.txt)"
mkdir -p "$PROF" || die "Can't create $PROF"
CAP=$(cd "$CAP" && pwd); PROF=$(cd "$PROF" && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/basestation-curate.XXXXXX"); trap 'rm -rf "$WORK"' EXIT

# Start clean, but keep the human-written files.
for x in apps tools dotfiles editors ai macos; do rm -rf "${PROF:?}/$x"; done
rm -f "$PROF"/REVIEW.md "$PROF"/secrets.txt "$PROF"/logins.tsv "$PROF"/files.conf "$PROF"/repos.tsv "$PROF"/profile.conf
mkdir -p "$PROF/apps" "$PROF/tools" "$PROF/macos"
[ -f "$PROF/overrides.txt" ] || cat >"$PROF/overrides.txt" <<'EOF'
# Your calls. They win over every rule. Rerun curate.sh after editing.
# keep: App Name        keep an app the rules would leave behind
# drop: App Name        leave an app behind
# folder: Movies copy   copy | archive | skip | ask
EOF

override() {  # override keep|drop|folder → matching values, one per line
  grep -i "^[[:space:]]*$1:" "$PROF/overrides.txt" 2>/dev/null | sed "s/^[[:space:]]*[A-Za-z]*:[[:space:]]*//; s/[[:space:]]*#.*$//; s/[[:space:]]*$//"
}
override keep >"$WORK/keep"; override drop >"$WORK/drop"; override folder >"$WORK/folders"
in_list() { grep -qixF -- "$1" "$2" 2>/dev/null; }

# ------------------------------------------------------------ knowledge --
# Popular apps that were installed by hand but have a Homebrew cask.
# bundle id → cask. Restore checks each one exists before installing.
cat >"$WORK/bundle2cask" <<'EOF'
com.google.Chrome	google-chrome
com.brave.Browser	brave-browser
org.mozilla.firefox	firefox
company.thebrowser.Browser	arc
com.microsoft.edgemac	microsoft-edge
com.tinyspeck.slackmacgap	slack
us.zoom.xos	zoom
com.microsoft.VSCode	visual-studio-code
com.todesktop.230313mzl4w4u92	cursor
com.exafunction.windsurf	windsurf
dev.zed.Zed	zed
com.sublimetext.4	sublime-text
notion.id	notion
com.spotify.client	spotify
com.figma.Desktop	figma
com.anthropic.claudefordesktop	claude
com.openai.chat	chatgpt
com.googlecode.iterm2	iterm2
com.mitchellh.ghostty	ghostty
dev.warp.Warp-Stable	warp
com.github.wez.wezterm	wezterm
net.kovidgoyal.kitty	kitty
com.raycast.macos	raycast
com.knollsoft.Rectangle	rectangle
com.docker.docker	docker-desktop
dev.orbstack.OrbStack	orbstack
com.postmanlabs.mac	postman
md.obsidian	obsidian
com.linear	linear-linear
com.hnc.Discord	discord
net.whatsapp.WhatsApp	whatsapp
ru.keepcoder.Telegram	telegram
org.whispersystems.signal-desktop	signal
com.microsoft.teams2	microsoft-teams
com.bitwarden.desktop	bitwarden
com.getdropbox.dropbox	dropbox
com.google.drivefs	google-drive
com.microsoft.OneDrive	onedrive
com.microsoft.Word	microsoft-word
com.microsoft.Excel	microsoft-excel
com.microsoft.Powerpoint	microsoft-powerpoint
com.microsoft.Outlook	microsoft-outlook
com.lwouis.alt-tab-macos	alt-tab
com.surteesstudios.Bartender	bartender
com.jordanbaird.Ice	jordanbaird-ice
org.p0deje.Maccy	maccy
com.colliderli.iina	iina
org.videolan.vlc	vlc
com.loom.desktop	loom
com.github.GitHubClient	github
com.tinyapp.TablePlus	tableplus
org.pqrs.Karabiner-Elements.Settings	karabiner-elements
org.hammerspoon.Hammerspoon	hammerspoon
eu.exelban.Stats	stats
com.freemacsoft.AppCleaner	appcleaner
com.pixelmatorteam.pixelmator.x	pixelmator-pro
com.getcleanshot.app-setapp	cleanshot
pl.maketheweb.cleanshotx	cleanshot
cc.ffitch.shottr	shottr
me.guillaumeb.MonitorControl	monitorcontrol
pro.betterdisplay.BetterDisplay	betterdisplay
com.grammarly.ProjectLlama	grammarly-desktop
net.kovidgoyal.calibre	calibre
com.electron.ollama	ollama-app
EOF

# Homebrew formula → mise tool. mise installs prebuilt binaries, so nothing
# compiles. On Intel this avoids hours of building from source.
cat >"$WORK/formula2mise" <<'EOF'
gh	gh
jq	jq
yq	yq
ripgrep	ripgrep
fd	fd
bat	bat
fzf	fzf
eza	eza
zoxide	zoxide
starship	starship
lazygit	lazygit
git-delta	delta
direnv	direnv
just	just
shellcheck	shellcheck
shfmt	shfmt
terraform	terraform
kubernetes-cli	kubectl
helm	helm
k9s	k9s
neovim	neovim
gum	gum
glow	glow
act	act
hugo	hugo
ruff	ruff
awscli	aws-cli
uv	uv
pnpm	pnpm
yarn	yarn
deno	deno
bun	bun
go	go
node	node
EOF

# Apps that must be there before you can work. Installed first (decision B3).
ESSENTIALS="bitwarden google-chrome arc brave-browser firefox microsoft-edge iterm2 ghostty warp wezterm kitty
visual-studio-code cursor windsurf zed claude slack raycast rectangle"

# Sign-in order and what to do (decision E5). order<TAB>cask-or-app<TAB>what to do
cat >"$WORK/logins" <<'EOF'
2	bitwarden	Log in with your master password and turn on Touch ID unlock
3	google-chrome	Sign in to Chrome to sync bookmarks, extensions and passwords
3	arc	Sign in to Arc to sync your spaces
3	brave-browser	Turn on Sync (Settings → Sync)
3	firefox	Sign in to Firefox to sync
3	microsoft-edge	Sign in to sync
10	claude	Sign in
10	chatgpt	Sign in
11	slack	Sign in to each workspace
12	zoom	Sign in
12	notion	Sign in
12	linear-linear	Sign in
12	figma	Sign in
12	microsoft-teams	Sign in
13	cursor	Sign in (your settings and extensions are already restored)
13	visual-studio-code	Sign in to GitHub for Copilot or Settings Sync, if you use them
13	windsurf	Sign in
13	zed	Sign in
14	raycast	Sign in; with Pro, Cloud Sync restores your settings, otherwise import your .rayconfig export
15	docker-desktop	Open once to finish setup; sign in to Docker Hub if you use it
15	orbstack	Open once to finish setup
16	dropbox	Sign in and choose which folders to sync
16	google-drive	Sign in; your Drive files appear again on their own
16	onedrive	Sign in and choose which folders to sync
17	microsoft-word	Sign in with your Microsoft account to activate Office
20	spotify	Sign in
20	whatsapp	Link it to your phone
20	telegram	Sign in with your phone number
20	signal	Link it to your phone
20	discord	Sign in
EOF

# ------------------------------------------------------------------ apps --

APPS="$CAP/apps/applications.tsv"
[ -f "$APPS" ] || die "The capture has no app list (apps/applications.tsv)"
CUTOFF=$(date -v-"${UNUSED_DAYS}"d +%Y-%m-%d 2>/dev/null || date -d "$UNUSED_DAYS days ago" +%Y-%m-%d)

: >"$WORK/left-paths"; : >"$WORK/casks"; : >"$WORK/appstore"; : >"$WORK/manual"; : >"$WORK/left"; : >"$WORK/check"; : >"$WORK/kept-names"
tail -n +2 "$APPS" | tr '\t' "$US" | while IFS="$US" read -r src last name bid _ver masid cask path arch _minos; do
  [ "$src" = "apple" ] && continue
  [ -z "$cask" ] && cask=$(awk -F'\t' -v b="$bid" '$1 == b {print $2; exit}' "$WORK/bundle2cask")
  reason=""
  if in_list "$name" "$WORK/drop"; then reason="you chose to leave it behind"
  elif [ "$TARGET" = intel ] && [ "$arch" = "iphone-ipad-app" ]; then reason="iPhone/iPad app; these only run on Apple Silicon (use the web version)"
  elif [ "$src" = "web-app" ]; then reason="web app; add it again from your browser"
  elif ! in_list "$name" "$WORK/keep"; then
    if [ "$last" = "never" ]; then reason="never opened"
    elif [ "$last" \< "$CUTOFF" ]; then reason="not opened since $last"
    fi
  fi
  if [ -n "$reason" ]; then printf '%s\t%s\n' "$name" "$reason" >>"$WORK/left"; echo "$path" >>"$WORK/left-paths"; continue; fi

  echo "$name" >>"$WORK/kept-names"
  if [ "$TARGET" = intel ] && [ "$arch" = "apple-silicon-only" ]; then
    printf '%s\t%s\n' "$name" "the copy on the old Mac only runs on Apple Silicon; restore checks for an Intel version" >>"$WORK/check"
  fi
  if [ -n "$cask" ]; then printf '%s\t%s\n' "$cask" "$name" >>"$WORK/casks"
  elif [ "$src" = "app-store" ] && [ -n "$masid" ]; then printf '%s\t%s\n' "$masid" "$name" >>"$WORK/appstore"
  else printf '%s\t%s\n' "$name" "$bid" >>"$WORK/manual"
  fi
done

# Casks that aren't apps (fonts, quicklook plugins...) come straight from the Brewfile.
if [ -f "$CAP/brew/Brewfile" ]; then
  sed -n 's/^cask "\([^"]*\)".*/\1/p' "$CAP/brew/Brewfile" | while read -r tok; do
    t=${tok##*/}
    awk -F'\t' -v a="$tok" -v b="$t" '$1 == a || $1 == b {f=1} END {exit !f}' "$WORK/casks" && continue
    awk -F'\t' -v t="$tok" '$2 == t' "$CAP/brew/cask-apps.tsv" 2>/dev/null | grep -q . && continue  # an app: decided above
    printf '%s\t%s\n' "$tok" "(no app: font or plugin)" >>"$WORK/casks"
  done
fi
sort -u "$WORK/casks" -o "$WORK/casks"

# Essentials: always Bitwarden, plus the kept apps you need to start working.
{ echo "bitwarden"; for e in $ESSENTIALS; do cut -f1 "$WORK/casks" | grep -qx "$e" && echo "$e"; done; } | awk '!seen[$0]++' >"$WORK/ess"
label() {  # token → "token  # App Name"
  while read -r t; do
    n=$(awk -F'\t' -v t="$t" '$1 == t {print $2; exit}' "$WORK/casks"); [ "$t" = bitwarden ] && [ -z "$n" ] && n="Bitwarden"
    case "$n" in "(no app"*|"") printf '%s\n' "$t" ;; *) printf '%-28s # %s\n' "$t" "$n" ;; esac
  done
}
label <"$WORK/ess" >"$PROF/apps/essentials.txt"
cut -f1 "$WORK/casks" | grep -vxF -f "$WORK/ess" | label >"$PROF/apps/casks.txt"
{ printf 'app_store_id\tname\n'; sort -t "$TAB" -k2 "$WORK/appstore"; } >"$PROF/apps/app-store.tsv"
{ printf 'name\tbundle_id\n'; sort "$WORK/manual"; } >"$PROF/apps/download-yourself.tsv"
{ printf 'name\treason\n'; sort "$WORK/left"; } >"$PROF/apps/left-behind.tsv"
{ printf 'name\tnote\n'; sort "$WORK/check"; } >"$PROF/apps/check-on-new-mac.tsv"
grep -vxF -e homebrew/core -e homebrew/cask -e homebrew/bundle -e homebrew/services -e homebrew/cask-fonts -e homebrew/cask-versions \
  "$CAP/brew/taps.txt" 2>/dev/null >"$PROF/apps/taps.txt"

# ----------------------------------------------------------------- tools --

mtoml="$PROF/tools/mise.toml"
printf '# Dev tools and runtimes, installed by mise from prebuilt binaries.\n[tools]\n' >"$mtoml"
add_tool() { grep -q "^\"\{0,1\}$1\"\{0,1\} = " "$mtoml" || printf '%s = "%s"\n' "$1" "$2" >>"$mtoml"; }
rt="$CAP/dev/runtimes.txt"
major() { sed -n "s/^$1[[:space:]]*v\{0,1\}\([0-9][0-9]*\).*/\1/p" "$rt" | head -n1; }
minor() { sed -n "s/^$1[[:space:]].*[^0-9]\([0-9][0-9]*\.[0-9][0-9]*\)\.[0-9].*/\1/p" "$rt" | head -n1; }
if [ -f "$rt" ]; then
  v=$(major node);   [ -n "$v" ] && add_tool node "$v"
  v=$(minor python3); [ -n "$v" ] && add_tool python "$v"
  v=$(minor go);     [ -n "$v" ] && add_tool go "$v"
  grep -q '^rustc' "$rt" && add_tool rust "stable"
  for t in bun deno pnpm uv; do grep -q "^$t " "$rt" && add_tool "$t" latest; done
fi
: >"$PROF/tools/brew-formulae.txt"
if [ -f "$CAP/brew/formulae-you-installed.txt" ]; then
  while read -r f; do
    [ -n "$f" ] || continue
    base=${f##*/}; base=${base%%@*}
    m=$(awk -F'\t' -v f="$base" '$1 == f {print $2; exit}' "$WORK/formula2mise")
    case "$base" in python|pyenv|nvm|rbenv|fnm|volta|asdf|mise) continue ;; esac   # replaced by mise
    if [ -n "$m" ] && { [ "$TARGET" = intel ] || [ "$m" = node ] || [ "$m" = go ]; }; then add_tool "$m" latest
    else echo "$f" >>"$PROF/tools/brew-formulae.txt"; fi
  done <"$CAP/brew/formulae-you-installed.txt"
fi
add_tool gh latest   # restore needs it to fetch this profile
[ -f "$CAP/dev/npm-global.txt" ] &&
  sed -n 's/^[├└│─ ]*\(@\{0,1\}[^@ ]*\)@.*/\1/p' "$CAP/dev/npm-global.txt" | grep -v -e '^npm$' -e '^corepack$' >"$PROF/tools/npm-global.txt"
[ -f "$CAP/dev/pipx.txt" ] && awk '{print $1}' "$CAP/dev/pipx.txt" >"$PROF/tools/uv-tools.txt"
[ -f "$CAP/dev/uv-tools.txt" ] && grep -v '^-' "$CAP/dev/uv-tools.txt" | awk '{print $1}' >>"$PROF/tools/uv-tools.txt"
[ -f "$CAP/dotfiles/_oh-my-zsh-custom.tsv" ] && cp "$CAP/dotfiles/_oh-my-zsh-custom.tsv" "$PROF/tools/oh-my-zsh-custom.tsv"
for x in "$PROF"/tools/*; do [ -s "$x" ] || rm -f "$x"; done

# -------------------------------------------------- config files and secrets --

: >"$WORK/secret-names"; : >"$WORK/eyes"
if [ -d "$CAP/dotfiles" ]; then
  mkdir -p "$PROF/dotfiles"
  (cd "$CAP/dotfiles" && find . -type f ! -name '_*' | sed 's|^\./||') | while IFS= read -r rel; do
    mkdir -p "$(dirname "$PROF/dotfiles/$rel")"
    cp "$CAP/dotfiles/$rel" "$PROF/dotfiles/$rel"
  done
  SHELLRC=""
  for rc in .zshrc .zprofile .zshenv .bashrc .bash_profile .profile .exports .extra .aliases .path; do
    f="$PROF/dotfiles/$rc"; [ -f "$f" ] || continue
    [ -z "$SHELLRC" ] && case "$rc" in .zshrc|.bashrc|.bash_profile) SHELLRC="$rc" ;; esac
    # export NAME="__REDACTED__" lines: the value moves to Bitwarden, the line goes.
    sed -n 's/^[[:space:]]*\(export[[:space:]]\{1,\}\)\{0,1\}\([A-Za-z_][A-Za-z0-9_]*\)=.*__REDACTED__.*/\2/p' "$f" >>"$WORK/secret-names"
    perl -i -ne 'print unless /^\s*(export\s+)?[A-Za-z_][A-Za-z0-9_]*=.*__REDACTED__/' "$f"
    if [ "$TARGET" = intel ]; then
      # Homebrew lives in /usr/local on Intel, not /opt/homebrew; mise replaces nvm/pyenv/rbenv.
      perl -i -pe 's{/opt/homebrew}{/usr/local}g;
        s{^(\s*[^#\n]*(?:nvm\.sh|NVM_DIR/bash_completion|pyenv init|rbenv init|pyenv virtualenv-init).*)$}{# basestation: replaced by mise: $1}' "$f"
    fi
  done
  if [ -n "$SHELLRC" ]; then
    {
      echo ""
      echo "# basestation: dev tools (prebuilt) and secrets from Bitwarden"
      echo 'command -v mise >/dev/null 2>&1 && eval "$(mise activate '"$( [ "$SHELLRC" = .zshrc ] && echo zsh || echo bash)"')"'
      echo '[ -f "$HOME/.config/basestation/secrets.env" ] && . "$HOME/.config/basestation/secrets.env"'
    } >>"$PROF/dotfiles/$SHELLRC"
  fi
fi
for x in editors ai; do [ -d "$CAP/$x" ] && cp -R "$CAP/$x" "$PROF/$x"; done
[ "$TARGET" = intel ] && rm -f "$PROF/ai/ollama-models.txt"
if [ -f "$CAP/secrets-found.tsv" ]; then
  awk -F'\t' '$2 ~ /^value of / {sub(/^value of /, "", $2); print $2}' "$CAP/secrets-found.tsv" >>"$WORK/secret-names"
fi
# Every remaining placeholder: an ENV_STYLE name restore can fill from Bitwarden,
# or something a human has to fix (a password inside a URL, a header, ...).
(cd "$PROF" && grep -rl '__REDACTED__' dotfiles editors ai 2>/dev/null) | while IFS= read -r f; do
  perl -ne 'next unless /__REDACTED__/;
    my $k = /"?([A-Za-z_][A-Za-z0-9_.-]*)"?\s*[:=]\s*"?__REDACTED__/ ? $1 : "";
    if ($k =~ /^[A-Z_][A-Z0-9_]*$/) { print "NAME\t$k\n" }
    else { chomp; s/^\s+//; print "EYES\t$ARGV:$.: $_\n" }' "$PROF/$f"
done | sed "s|$PROF/||" >"$WORK/placeholders"
awk -F'\t' '$1 == "NAME" {print $2}' "$WORK/placeholders" >>"$WORK/secret-names"
awk -F'\t' '$1 == "EYES" {print $2}' "$WORK/placeholders" >"$WORK/eyes"
grep -E '^[A-Z_][A-Z0-9_]*$' "$WORK/secret-names" | sort -u >"$PROF/secrets.txt"
[ -s "$PROF/secrets.txt" ] || rm -f "$PROF/secrets.txt"

# ----------------------------------------------------------------- macOS --

if [ -f "$CAP/macos/settings.tsv" ]; then
  # iCloud flags are set by signing in, not by a script.
  grep -v -e "${TAB}FXICloudDrive" "$CAP/macos/settings.tsv" >"$PROF/macos/settings.tsv"
fi
if [ -f "$CAP/macos/dock-apps.txt" ]; then
  grep -vxF -f "$WORK/left-paths" "$CAP/macos/dock-apps.txt" >"$PROF/macos/dock-apps.txt"
fi
[ -f "$CAP/macos/dock-folders.txt" ] && cp "$CAP/macos/dock-folders.txt" "$PROF/macos/"
[ -d "$CAP/macos/app-prefs" ] && cp -R "$CAP/macos/app-prefs" "$PROF/macos/app-prefs"
[ -d "$CAP/macos/iterm2-dynamic-profiles" ] && cp -R "$CAP/macos/iterm2-dynamic-profiles" "$PROF/macos/"
[ -f "$CAP/macos/default-apps.tsv" ] && cp "$CAP/macos/default-apps.tsv" "$PROF/macos/"

# ---------------------------------------------------------------- logins --

{
  printf 'order\tapp\twhat to do\n'
  printf '1\tApple ID\tSystem Settings → Sign in: turns on iCloud, Keychain, Notes, Photos and the App Store\n'
  cut -f1 "$WORK/casks" | while read -r c; do
    l=$(awk -F'\t' -v c="$c" '$2 == c' "$WORK/logins")
    if [ -n "$l" ]; then echo "$l"
    else
      n=$(awk -F'\t' -v c="$c" '$1 == c {print $2; exit}' "$WORK/casks")
      case "$n" in "(no app"*) ;; *) printf '30\t%s\tOpen it and sign in if it asks\n' "$c" ;; esac
    fi
  done
  tail -n +2 "$PROF/apps/app-store.tsv" | cut -f2 | while read -r n; do printf '30\t%s\tOpen it and sign in if it asks\n' "$n"; done
} | sort -t "$TAB" -k1,1n -s >"$PROF/logins.tsv"

# ----------------------------------------------------------------- files --

repo_dirs="$WORK/repo-dirs"
tail -n +2 "$CAP/repos.tsv" 2>/dev/null | cut -f2 | sed 's|^~/||; s|/.*||' | sort -u >"$repo_dirs"
[ -f "$CAP/repos.tsv" ] && cp "$CAP/repos.tsv" "$PROF/repos.tsv"
{
  printf '# policy\tfolder\tsize on old Mac\n'
  printf '# copy: into place · archive: into a "From old Mac" subfolder · repos: re-cloned from GitHub · skip · ask: you decide at restore\n'
  photos=$(grep -c '^Photos library:' "$CAP/data/cloud-and-photos.txt" 2>/dev/null)
  tail -n +2 "$CAP/data/home-folders.tsv" 2>/dev/null | tr '\t' "$US" | while IFS="$US" read -r _kb size folder; do
    name=${folder#\~/}
    case "$name" in
      Documents|Desktop|Pictures) pol=copy ;;
      Downloads) pol=archive ;;
      Applications|Library|Public) continue ;;
      Movies|Music) pol=ask ;;
      *) if grep -qxF "$name" "$repo_dirs"; then pol=repos; else pol=ask; fi ;;
    esac
    o=$(awk -v n="$name" 'tolower($1) == tolower(n) {print $2; exit}' "$WORK/folders")
    [ -n "$o" ] && pol=$o
    [ "$name" = Pictures ] && [ "${photos:-0}" -gt 0 ] && size="$size, including the Photos library (decided separately below)"
    printf '%s\t%s\t%s\n' "$pol" "$name" "$size"
  done
  [ -s "$CAP/macos/fonts-yours.txt" ] && printf 'copy\tLibrary/Fonts\t%s fonts\n' "$(wc -l <"$CAP/macos/fonts-yours.txt" | tr -d ' ')"
  # The Photos library gets its own decision: skip it if you use iCloud Photos.
  sed -n 's/^Photos library: ~\/\(.*\) (\(.*\))$/ask\t\1\t\2 (say no if you use iCloud Photos)/p' "$CAP/data/cloud-and-photos.txt" 2>/dev/null
} >"$PROF/files.conf"

# --------------------------------------------------------------- settings --

old_name=$(sed -n 's/^computer_name: //p' "$CAP/system.txt")
old_user=$(sed -n 's/^user: //p' "$CAP/system.txt")
old_host=$(sed -n 's/^local_hostname: //p' "$CAP/system.txt")
[ -n "$old_host" ] || old_host=$(printf '%s' "$old_name" | tr -d "'" | tr -cs 'A-Za-z0-9' '-' | sed 's/-*$//')
old_host="$old_host.local"
cat >"$PROF/profile.conf" <<EOF
# Written by curate.sh $VERSION. Edit OLD_MAC_HOST if the old Mac has a different network name.
TARGET=$TARGET
CAPTURE=$(basename "$CAP")
OLD_MAC_HOST=$old_host
OLD_MAC_USER=$old_user
CURATED=$(date +%Y-%m-%d)
EOF

# ---------------------------------------------------------------- REVIEW --

rows() { local n; n=$(wc -l <"$1" 2>/dev/null | tr -d ' '); echo $(( ${n:-1} > 0 ? ${n:-1} - 1 : 0 )); }
lines() { if [ -f "$1" ]; then wc -l <"$1" | tr -d ' '; else echo 0; fi; }
bullets() { tail -n +2 "$1" | awk -F'\t' '{printf "- %s: %s\n", $1, $2}'; }

{
  echo "# Review: what restore will do"
  echo
  echo "From capture \`$(basename "$CAP")\` of **$old_name**, for a new **$( [ "$TARGET" = intel ] && echo "Intel" || echo "Apple Silicon") Mac**. Curated $(date '+%-d %b %Y')."
  echo
  echo "Change anything by adding a line to \`overrides.txt\` (for example \`keep: Figma\`) and running curate again."
  echo
  echo "| | |"
  echo "|---|---|"
  echo "| Essentials, installed first | $(lines "$PROF/apps/essentials.txt") |"
  echo "| Other apps via Homebrew | $(lines "$PROF/apps/casks.txt") |"
  echo "| App Store apps (you click Get) | $(rows "$PROF/apps/app-store.tsv") |"
  echo "| Apps to download yourself | $(rows "$PROF/apps/download-yourself.tsv") |"
  echo "| **Left behind** | **$(rows "$PROF/apps/left-behind.tsv")** |"
  echo "| Dev tools via mise (prebuilt) | $(grep -c ' = ' "$mtoml") |"
  echo "| Tools via Homebrew formulae | $(lines "$PROF/tools/brew-formulae.txt") |"
  echo "| Config files | $(find "$PROF/dotfiles" -type f 2>/dev/null | wc -l | tr -d ' ') |"
  echo "| Secrets to keep in Bitwarden | $(lines "$PROF/secrets.txt") |"
  echo

  echo "## Essentials (installed first, about 10 minutes)"
  echo
  sed 's/^\([^ ]*\) *# \(.*\)$/\2 (`\1`)/; s/^/- /' "$PROF/apps/essentials.txt"
  echo
  echo "## Other apps"
  echo
  if [ -s "$PROF/apps/casks.txt" ]; then sed 's/^\([^ ]*\) *# \(.*\)$/\2/' "$PROF/apps/casks.txt" | tr '\n' ',' | sed 's/,$//; s/,/, /g'; echo; else echo "None."; fi
  echo
  if [ "$(rows "$PROF/apps/app-store.tsv")" -gt 0 ]; then
    echo "**App Store** (restore opens each page; you click Get): $(tail -n +2 "$PROF/apps/app-store.tsv" | cut -f2 | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
    echo
  fi
  if [ "$(rows "$PROF/apps/download-yourself.tsv")" -gt 0 ]; then
    echo "**Download yourself** (no Homebrew cask known yet; Claude can look for one during curation):"
    echo
    tail -n +2 "$PROF/apps/download-yourself.tsv" | awk -F'\t' '{printf "- %s (`%s`)\n", $1, $2}'
    echo
  fi

  echo "## Left behind"
  echo
  if [ "$(rows "$PROF/apps/left-behind.tsv")" -gt 0 ]; then bullets "$PROF/apps/left-behind.tsv"; else echo "Nothing."; fi
  echo

  if [ "$(rows "$PROF/apps/check-on-new-mac.tsv")" -gt 0 ]; then
    echo "## Might not run on Intel"
    echo
    bullets "$PROF/apps/check-on-new-mac.tsv"
    echo
  fi

  echo "## Dev tools"
  echo
  echo "Through **mise**, from prebuilt binaries:"
  echo
  echo '```toml'
  grep ' = ' "$mtoml"
  echo '```'
  echo
  if [ -s "$PROF/tools/brew-formulae.txt" ]; then
    echo "Through Homebrew: $(tr '\n' ',' <"$PROF/tools/brew-formulae.txt" | sed 's/,$//; s/,/, /g')."
    [ "$TARGET" = intel ] && echo "On Intel, any of these without a prebuilt download would compile from source. Restore checks first and skips those, listing them for you, instead of starting an hours-long build."
    echo
  fi
  [ -s "$PROF/tools/npm-global.txt" ] && { echo "Global npm packages: $(tr '\n' ',' <"$PROF/tools/npm-global.txt" | sed 's/,$//; s/,/, /g')."; echo; }
  [ -s "$PROF/tools/uv-tools.txt" ] && { echo "Python tools (via uv): $(tr '\n' ',' <"$PROF/tools/uv-tools.txt" | sed 's/,$//; s/,/, /g')."; echo; }

  if [ -s "$PROF/secrets.txt" ]; then
    echo "## Secrets"
    echo
    echo "These names were found in your config files. Their values were never captured. During restore, after you unlock Bitwarden, you're asked for each value once. They're saved in a Bitwarden note called \`basestation-env\` and in \`~/.config/basestation/secrets.env\` (readable only by you), which your shell loads."
    echo
    sed 's/^/- `/; s/$/`/' "$PROF/secrets.txt"
    echo
  fi
  if [ -s "$WORK/eyes" ]; then
    echo "## Needs your eyes"
    echo
    echo "These lines held a secret that can't be filled in automatically (for example a password inside a URL). Fix them in the profile, or restore will list them as \"needs you\"."
    echo
    sed 's/^/- `/; s/$/`/' "$WORK/eyes"
    echo
  fi

  echo "## Your files"
  echo
  echo "| What happens | Folder | Size |"
  echo "|---|---|---|"
  grep -v '^#' "$PROF/files.conf" | awk -F'\t' '{
    p = $1; if (p == "copy") p = "Copied into place"; else if (p == "archive") p = "Copied into a \"From old Mac\" subfolder";
    else if (p == "repos") p = "Re-cloned from GitHub"; else if (p == "skip") p = "Not copied"; else if (p == "ask") p = "You decide at restore";
    printf "| %s | `%s` | %s |\n", p, $2, $3 }'
  echo
  if [ -f "$PROF/repos.tsv" ]; then
    echo "$(rows "$PROF/repos.tsv") git repos are re-cloned into the same folders. $(awk -F'\t' 'NR > 1 && $1 != "safe"' "$PROF/repos.tsv" | wc -l | tr -d ' ') have work that isn't on GitHub; push it from the old Mac first (see the capture's SUMMARY.md)."
    echo
  fi

  if [ "$TARGET" = intel ]; then
    echo "## Because the new Mac is Intel"
    echo
    echo "- Command-line tools and runtimes come through **mise**, which downloads prebuilt binaries. Homebrew stopped building Intel packages for new versions in September 2026, so the same tools through Homebrew would often compile from source."
    echo "- Config files are adjusted: \`/opt/homebrew\` paths become \`/usr/local\`, and nvm/pyenv/rbenv start-up lines are commented out because mise replaces them."
    echo "- iPhone/iPad apps can't run on Intel, so they're left behind. Local AI models (Ollama) aren't re-downloaded; they run slowly without Apple Silicon."
    echo "- Homebrew drops Intel completely in September 2027, and macOS 26 is the last macOS for Intel. Keep this profile current, so moving to the next Mac is one command."
    echo
  fi
} >"$PROF/REVIEW.md"

printf '✓ Profile written to %s\n  Read %s/REVIEW.md, then edit overrides.txt and rerun if anything should change.\n' "$PROF" "$PROF"
