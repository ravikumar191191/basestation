#!/bin/bash
#
# basestation capture: a read-only inventory of how this Mac is set up.
#
# What it records
#   Apps (and when you last opened each), Homebrew packages, dev tools and
#   runtimes, editor and AI-coding-tool settings, macOS preferences, Dock,
#   fonts, git repos with unsaved work, and how much data sits in each folder.
#   Config files (dotfiles) are copied after a secret scrubber has run on them.
#
# What it never does
#   Change anything outside its own output folder. Copy passwords, SSH keys,
#   tokens, Keychain items, browser data, mail, messages, photos or documents.
#   Read serial numbers. A file holding a private key, or one the scrubber
#   can't process, is skipped and listed instead of copied.
#
# Runs with the bash 3.2 that ships with macOS. Needs no installs.
# Run `bash capture.sh --help` for options.

# shellcheck disable=SC2010  # ls | grep is only used on folder names we control
VERSION="0.2.0"

usage() {
  cat <<'EOF'
basestation capture: a read-only inventory of how this Mac is set up.

Usage:
  bash capture.sh [options]

Options:
  --quick              Skip the slow parts: the git repo scan and folder sizes.
  --out DIR            Where to write the capture
                       (default: ~/basestation-capture-<mac>-<date>).
  --push OWNER/REPO    Commit the capture to your PRIVATE profile repo on GitHub.
                       Refuses to push to a repo that anyone can see.
  --from DIR           With --push: send an existing capture instead of
                       making a new one.
  -h, --help           Show this help.

It writes only inside the output folder. It never copies passwords, SSH keys,
tokens, Keychain items, browser data, mail, messages, photos or documents.
EOF
}

# ---------------------------------------------------------------- arguments --

QUICK=0; OUT=""; PUSH_REPO=""; FROM=""
while [ $# -gt 0 ]; do
  case "$1" in
    --quick) QUICK=1 ;;
    --out)   OUT="${2:-}"; shift ;;
    --push)  PUSH_REPO="${2:-}"; shift ;;
    --from)  FROM="${2:-}"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac
  shift
done

# -------------------------------------------------------------------- output --

if [ -t 1 ]; then
  BOLD=$'\033[1m'; DIM=$'\033[2m'; YEL=$'\033[33m'; GRN=$'\033[32m'; RST=$'\033[0m'
else
  BOLD=""; DIM=""; YEL=""; GRN=""; RST=""
fi

CURRENT="start"
LOG="/dev/null"
say()  { printf '%s\n' "$*"; }
note() { printf '   %s\n' "$*"; }
warn() { printf '   %s! %s%s\n' "$YEL" "$*" "$RST"; echo "WARN [$CURRENT] $*" >>"$LOG"; }
die()  { printf '%s✗ %s%s\n' "$YEL" "$*" "$RST" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# On a Mac without Xcode command line tools, running /usr/bin/git or
# /usr/bin/python3 opens an "install developer tools" dialog. Avoid that.
CLT=0
if [ "$(uname -s)" != "Darwin" ] || xcode-select -p >/dev/null 2>&1; then CLT=1; fi
have_real() {
  local p
  p=$(command -v "$1" 2>/dev/null) || return 1
  if [ "$CLT" = 0 ]; then
    case "$p" in /usr/bin/git|/usr/bin/python3|/usr/bin/pip3|/usr/bin/make|/usr/bin/clang|/usr/bin/gcc) return 1 ;; esac
  fi
  return 0
}

# A remote URL as configured, minus any user:password@ part. `git remote get-url`
# would apply insteadOf rewrites from ~/.gitconfig, which can carry credentials.
remote_url() {  # remote_url <repo-dir> [remote-name]
  git --no-optional-locks -C "$1" config --get "remote.${2:-origin}.url" 2>/dev/null | sed -E 's#(://)[^/@]+@#\1#'
}

# shellcheck disable=SC2088  # the ~ is meant literally: a display path
tildify() { case "$1" in "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;; *) printf '%s' "$1" ;; esac; }
count_lines() { if [ -f "$1" ]; then wc -l <"$1" | tr -d ' '; else echo 0; fi; }
rows() { local n; n=$(count_lines "$1"); [ "$n" -gt 0 ] && n=$((n - 1)); echo "$n"; }

FAILED_SECTIONS=""
section() {  # section "Title" function
  CURRENT="$1"
  printf '\n%s→ %s%s\n' "$BOLD" "$1" "$RST"
  echo "== $1" >>"$LOG"
  if ! "$2"; then
    FAILED_SECTIONS="${FAILED_SECTIONS}- $1
"
    warn "parts of this couldn't be read; details in capture.log"
  fi
}

# ------------------------------------------------------------ perl helpers --
# macOS ships perl with JSON::PP, so these work on a fresh Mac.

write_helpers() {
  SCRUB="$WORK/scrub.pl"; MCP="$WORK/mcp.pl"; BREWPL="$WORK/brew.pl"

  # scrub.pl <label>: stdin → stdout with secrets replaced by __REDACTED__.
  # Each redaction is appended to $BS_FINDINGS as "<label>\t<what>".
  cat >"$SCRUB" <<'PERL'
use strict; no warnings;
my $sweep = ($ARGV[0] // '') eq '--sweep'; shift @ARGV if $sweep;
my $label = shift @ARGV // 'file';
my $plist = ($label =~ /\.plist$/);
my @found;
my $kw = qr/(?:token|secret|passw(?:or)?d|api[_-]?key|apikey|access[_-]?key|private[_-]?key|client[_-]?secret|credential|bearer|session[_-]?key|licen[cs]e[_-]?key|serial[_-]?(?:number|key))/i;
my @patterns = (
  ['GitHub token',       qr/\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})/],
  ['Anthropic API key',  qr/\bsk-ant-[A-Za-z0-9_-]{16,}/],
  ['OpenAI-style key',   qr/\bsk-(?:proj-|live-|test-)?[A-Za-z0-9_-]{20,}/],
  ['Slack token',        qr/\bxox[abposr]-[A-Za-z0-9-]{10,}/],
  ['AWS access key',     qr/\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/],
  ['Google API key',     qr/\bAIza[0-9A-Za-z_-]{35}/],
  ['GitLab token',       qr/\bglpat-[A-Za-z0-9_-]{20,}/],
  ['npm token',          qr/\bnpm_[A-Za-z0-9]{36}\b/],
  ['Hugging Face token', qr/\bhf_[A-Za-z0-9]{30,}/],
  ['Stripe key',         qr/\b[rs]k_(?:live|test)_[A-Za-z0-9]{16,}/],
  ['JWT',                qr/\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/],
);
sub keep_value { my $v = shift; $v =~ s/^\s+|\s+$//g; $v =~ s/^["']|["'],?$//g;
  return 1 if $v eq '' || $v =~ /^__REDACTED__/;
  return 1 if $v =~ /^(?:-?\d+(?:\.\d+)?|true|false|yes|no|null|none|nil)$/i;
  return 1 if $v =~ /^[\$`]/;            # a reference like $(bw get ...) or ${VAR}, not a secret
  return 1 if $v =~ /^[\{\[]/;           # start of a nested block
  return 0 }
local $/ = $plist ? undef : "\n";
while (my $line = <STDIN>) {
  for my $p (@patterns) { my ($name, $re) = @$p; push @found, $name if $line =~ s/$re/__REDACTED__/g; }
  push @found, 'password in a URL' if $line =~ s{(\b[a-z][a-z0-9+.-]*://)[^/\s:@'"]+:[^/\s@'"]+@}{${1}__REDACTED__@}gi;
  push @found, 'npm auth token'    if $line =~ s/(:_auth(?:Token)?\s*=\s*)[^\s"']+/${1}__REDACTED__/g;
  if ($sweep) {
    # final pass over the finished capture: known token shapes only
  } elsif ($plist) {
    $line =~ s{(<key>([^<]*)</key>\s*<string>)([^<]*)(</string>)}{
      my ($a, $k, $v, $b) = ($1, $2, $3, $4);
      if ($k =~ $kw && !keep_value($v)) { push @found, "value of $k"; $a . '__REDACTED__' . $b } else { $a . $v . $b }
    }ge;
  } else {
    # "someToken": "value"   (JSON)
    $line =~ s{("([^"]*)"\s*:\s*)"([^"]*)"}{
      my ($a, $k, $v) = ($1, $2, $3);
      if ($k =~ $kw && !keep_value($v)) { push @found, "value of $k"; $a . '"__REDACTED__"' } else { $a . '"' . $v . '"' }
    }ge;
    # export SOME_TOKEN=value / some_token = "value" / token: value   (shell, toml, yaml, ini)
    if ($line =~ /^(\s*(?:export\s+|setenv\s+)?)([A-Za-z_][A-Za-z0-9_.-]*)(\s*[=:]\s*)(.*?)(\s*)$/s) {
      my ($pre, $name, $op, $val, $trail) = ($1, $2, $3, $4, $5);
      if ($name =~ $kw && !keep_value($val)) { $line = $pre . $name . $op . '"__REDACTED__"' . $trail; push @found, "value of $name"; }
    }
  }
  print $line;
}
if (@found && $ENV{BS_FINDINGS} && open(my $o, '>>', $ENV{BS_FINDINGS})) { print $o "$label\t$_\n" for @found; }
PERL

  # mcp.pl <file> [claude]: print MCP server config with env/header values removed.
  cat >"$MCP" <<'PERL'
use strict; no warnings; use JSON::PP;
my ($file, $mode) = @ARGV;
open(my $fh, '<', $file) or exit 1; local $/; my $raw = <$fh>; close $fh;
my $d = eval { JSON::PP->new->relaxed->decode($raw) }; exit 1 unless ref $d;
my @found;
sub walk { my ($x) = @_;
  if (ref $x eq 'HASH') {
    for my $k (sort keys %$x) {
      if ($k =~ /^(?:env|headers)$/i && ref $x->{$k} eq 'HASH') {
        for my $e (sort keys %{$x->{$k}}) {
          my $v = $x->{$k}{$e};
          next if !defined $v || ref $v || $v eq '' || $v =~ /^\$\{?[A-Za-z_]/;
          $x->{$k}{$e} = '__REDACTED__'; push @found, "value of $e";
        }
      } else { walk($x->{$k}) }
    }
  } elsif (ref $x eq 'ARRAY') { walk($_) for @$x }
}
my $out = $d;
if (($mode // '') eq 'claude') {
  $out = { user => ($d->{mcpServers} // {}) };
  my $p = $d->{projects} // {};
  for my $path (sort keys %$p) { my $m = $p->{$path}{mcpServers}; $out->{projects}{$path} = $m if ref $m eq 'HASH' && %$m; }
}
walk($out);
if (@found && $ENV{BS_FINDINGS} && open(my $o, '>>', $ENV{BS_FINDINGS})) { print $o "$ENV{BS_LABEL}\t$_\n" for @found; }
print JSON::PP->new->pretty->canonical->encode($out);
PERL

  # brew.pl <dir>: turn `brew info --json=v2 --installed` into readable tables.
  cat >"$BREWPL" <<'PERL'
use strict; no warnings; use JSON::PP;
my $dir = shift; local $/; my $raw = <STDIN>; exit 1 unless $raw;
my $d = JSON::PP->new->decode($raw);
sub clean { my $s = shift // ''; $s =~ s/[\t\r\n]+/ /g; $s }
open(my $f, '>', "$dir/formulae.tsv") or exit 1;
print $f "name\tversion\tyou_installed\tdescription\n";
for my $x (@{$d->{formulae} || []}) {
  my $i = ($x->{installed} && @{$x->{installed}}) ? $x->{installed}[-1] : {};
  print $f join("\t", $x->{full_name} // $x->{name}, $i->{version} // '', ($i->{installed_on_request} ? 'yes' : 'no'), clean($x->{desc})), "\n";
}
open(my $c, '>', "$dir/casks.tsv") or exit 1; open(my $m, '>', "$dir/cask-apps.tsv") or exit 1;
print $c "token\tversion\tapps\tdescription\n";
for my $x (@{$d->{casks} || []}) {
  my @apps;
  for my $art (@{$x->{artifacts} || []}) {
    next unless ref $art eq 'HASH' && ref $art->{app} eq 'ARRAY';
    for my $e (@{$art->{app}}) { my $n = ref $e eq 'HASH' ? ($e->{target} // '') : $e; $n =~ s{.*/}{}; push @apps, $n if $n =~ /\.app$/; }
  }
  my $tok = $x->{full_token} // $x->{token};
  print $c join("\t", $tok, $x->{installed} // '', join(', ', @apps), clean($x->{desc})), "\n";
  print $m "$_\t$tok\n" for @apps;
}
PERL
}

# ------------------------------------------------------------- safe copying --

MAX_BYTES=1048576
copy_scrubbed() {  # copy_scrubbed <src> <dest-relative-to-OUT> [max-bytes]
  local src="$1" rel="$2" max="${3:-$MAX_BYTES}" dest size
  [ -f "$src" ] || return 0
  dest="$OUT/$rel"
  size=$(wc -c <"$src" 2>/dev/null | tr -d ' ')
  if [ "${size:-0}" -gt "$max" ]; then printf '%s\ttoo big to copy (%s bytes)\n' "$rel" "$size" >>"$SKIPPED"; return 0; fi
  if [ "${size:-0}" -gt 0 ] && ! grep -Iq . "$src" 2>/dev/null; then printf '%s\tbinary file\n' "$rel" >>"$SKIPPED"; return 0; fi
  if grep -q 'PRIVATE KEY-----' "$src" 2>/dev/null; then printf '%s\tcontains a private key, never copied\n' "$rel" >>"$SKIPPED"; return 0; fi
  mkdir -p "$(dirname "$dest")"
  if ! BS_FINDINGS="$FINDINGS" perl "$SCRUB" "$rel" <"$src" >"$dest" 2>>"$LOG"; then
    rm -f "$dest"; printf '%s\tscrubber failed, not copied\n' "$rel" >>"$SKIPPED"
  fi
}

copy_tree() {  # copy_tree <src-dir> <dest-relative-to-OUT> [max-files]
  local src="$1" rel="$2" max="${3:-300}"
  [ -d "$src" ] || return 0
  find -H "$src" \( -name .git -o -name node_modules -o -name .DS_Store -o -name __pycache__ \
      -o -name plugged -o -name pack -o -name cache -o -name Cache -o -name globalStorage \
      -o -name workspaceStorage -o -name History -o -name '*.log' -o -name .venv \) -prune \
      -o \( -type f -o -type l \) -print0 2>/dev/null |
  { n=0
    while IFS= read -r -d '' f; do
      n=$((n + 1))
      if [ "$n" -gt "$max" ]; then printf '%s\tmore than %s files, stopped copying\n' "$rel" "$max" >>"$SKIPPED"; break; fi
      copy_scrubbed "$f" "$rel/${f#"$src"/}"
    done; }
}

# ------------------------------------------------------------------ system --

cap_system() {
  local mem disk
  mem=$(sysctl -n hw.memsize 2>/dev/null)
  disk=$(df -h /System/Volumes/Data 2>/dev/null || df -h / 2>/dev/null)
  {
    echo "capture_version: $VERSION"
    echo "captured_at: $(date '+%Y-%m-%d %H:%M %Z')"
    echo "computer_name: $(scutil --get ComputerName 2>/dev/null || hostname)"
    echo "local_hostname: $(scutil --get LocalHostName 2>/dev/null)"
    echo "user: $(id -un)"
    echo "macos: $(sw_vers -productVersion 2>/dev/null) ($(sw_vers -buildVersion 2>/dev/null))"
    echo "model: $(sysctl -n hw.model 2>/dev/null)"
    echo "chip: $(sysctl -n machdep.cpu.brand_string 2>/dev/null) [$(uname -m)]"
    [ -n "$mem" ] && echo "memory_gb: $((mem / 1073741824))"
    echo "disk_used: $(printf '%s\n' "$disk" | awk 'NR==2 {print $3 " of " $2}')"
    echo "shell: ${SHELL:-unknown}"
    echo "filevault: $(fdesetup status 2>/dev/null | head -n1)"
    echo "xcode_command_line_tools: $(xcode-select -p 2>/dev/null || echo 'not installed')"
    if [ -f /Library/Apple/usr/share/rosetta/rosetta ]; then echo "rosetta: installed"; else echo "rosetta: not installed"; fi
    echo "homebrew: ${BREW:-not installed}"
  } >"$OUT/system.txt" 2>>"$LOG"
  note "$(grep '^macos:' "$OUT/system.txt" | cut -d' ' -f2-) on $(grep '^model:' "$OUT/system.txt" | cut -d' ' -f2-)"
}

# ---------------------------------------------------------------- homebrew --

cap_homebrew() {
  local d="$OUT/brew" ok=0
  mkdir -p "$d"
  if [ -z "$BREW" ]; then note "Homebrew isn't installed here"; echo "not installed" >"$d/NOT_INSTALLED"; return 0; fi
  export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1
  "$BREW" bundle dump --file="$d/Brewfile" --force --describe >>"$LOG" 2>&1 || ok=1
  "$BREW" tap >"$d/taps.txt" 2>>"$LOG"
  "$BREW" leaves --installed-on-request >"$d/formulae-you-installed.txt" 2>>"$LOG" ||
    "$BREW" leaves >"$d/formulae-you-installed.txt" 2>>"$LOG"
  "$BREW" list --cask --versions >"$d/casks.txt" 2>>"$LOG"
  "$BREW" info --json=v2 --installed 2>>"$LOG" | perl "$BREWPL" "$d" 2>>"$LOG" || ok=1
  note "$(count_lines "$d/formulae-you-installed.txt") command-line tools you installed, $(count_lines "$d/casks.txt") apps"
  return $ok
}

# -------------------------------------------------------------------- apps --

cap_apps() {
  local d="$OUT/apps" tsv cutoff
  mkdir -p "$d"; tsv="$d/applications.tsv"
  printf 'source\tlast_opened\tname\tbundle_id\tversion\tapp_store_id\thomebrew_cask\tpath\tarch\tmin_macos\n' >"$tsv"
  find /Applications "$HOME/Applications" -maxdepth 2 -name '*.app' -prune -print 2>/dev/null | sort -f |
  while IFS= read -r app; do
    local base name bid ver md last masid cask src exe kind arch minos
    base=$(basename "$app"); name="${base%.app}"
    bid=$(defaults read "$app/Contents/Info" CFBundleIdentifier 2>/dev/null)
    ver=$(defaults read "$app/Contents/Info" CFBundleShortVersionString 2>/dev/null)
    minos=$(defaults read "$app/Contents/Info" LSMinimumSystemVersion 2>/dev/null)
    # Which processors can run it? iPhone/iPad apps (a Wrapper folder) need Apple Silicon.
    if [ -d "$app/Wrapper" ] || [ -d "$app/WrappedBundle" ]; then arch="iphone-ipad-app"
    else
      exe=$(defaults read "$app/Contents/Info" CFBundleExecutable 2>/dev/null)
      kind=$(file -b "$app/Contents/MacOS/${exe:-$name}" 2>/dev/null)
      case "$kind" in
        *x86_64*arm64*|*arm64*x86_64*) arch="universal" ;;
        *arm64*)  arch="apple-silicon-only" ;;
        *x86_64*) arch="intel-only" ;;
        *)        arch="unknown" ;;
      esac
    fi
    md=$(mdls -name kMDItemLastUsedDate -name kMDItemAppStoreAdamID "$app" 2>/dev/null)
    last=$(printf '%s\n' "$md" | awk -F' = ' '/kMDItemLastUsedDate/ {print substr($2, 1, 10)}')
    masid=$(printf '%s\n' "$md" | awk -F' = ' '/kMDItemAppStoreAdamID/ {print $2}')
    [ "$last" = "(null)" ] && last=""
    [ "$masid" = "(null)" ] && masid=""
    cask=""
    [ -f "$OUT/brew/cask-apps.tsv" ] && cask=$(awk -F'\t' -v n="$base" '$1 == n {print $2; exit}' "$OUT/brew/cask-apps.tsv")
    if [ -n "$cask" ]; then src=homebrew
    elif [ -e "$app/Contents/_MASReceipt" ]; then src="app-store"
    else
      case "$bid" in
        com.apple.*) src=apple ;;
        com.google.Chrome.app.*|com.microsoft.edgemac.app.*|*.webapp|*.webapp.*) src=web-app ;;
        *) src=manual ;;
      esac
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$src" "${last:-never}" "$name" "$bid" "$ver" "$masid" "$cask" "$(tildify "$app")" "$arch" "$minos" >>"$tsv"
  done

  if have mas; then mas list >"$d/app-store-list.txt" 2>>"$LOG"; fi

  osascript -e 'tell application "System Events" to get the name of every login item' 2>>"$LOG" |
    tr ',' '\n' | sed 's/^ *//' | grep -v '^$' >"$d/login-items.txt"
  ls -1 "$HOME/Library/LaunchAgents" >"$d/launch-agents.txt" 2>/dev/null

  cutoff=$(date -v-365d +%Y-%m-%d 2>/dev/null || date -d '365 days ago' +%Y-%m-%d 2>/dev/null)
  awk -F'\t' -v c="$cutoff" 'NR > 1 && $1 != "apple" && ($2 == "never" || $2 < c)' "$tsv" >"$d/not-opened-in-a-year.tsv"
  awk -F'\t' 'NR > 1 && ($9 == "apple-silicon-only" || $9 == "iphone-ipad-app")' "$tsv" >"$d/apple-silicon-only.tsv"
  note "$(rows "$tsv") apps; $(count_lines "$d/not-opened-in-a-year.tsv") not opened in the last year; $(count_lines "$d/apple-silicon-only.tsv") need Apple Silicon"
}

# ---------------------------------------------------------------- dotfiles --

DOTFILES='.zshrc .zprofile .zshenv .zlogin .zlogout .bashrc .bash_profile .profile
.aliases .functions .exports .path .extra .inputrc .editorconfig
.gitconfig .gitignore_global .gitignore .gitattributes .gitmessage
.vimrc .ideavimrc .tmux.conf .screenrc .wgetrc .curlrc .hushlogin .p10k.zsh
.npmrc .yarnrc .yarnrc.yml .tool-versions .nvmrc .python-version .ruby-version
.wezterm.lua .aerospace.toml .yabairc .skhdrc .aider.conf.yml .psqlrc .sqliterc
.ssh/config
.config/starship.toml .config/git/config .config/git/ignore .config/gh/config.yml
.config/karabiner/karabiner.json .config/mise/config.toml .config/zed/settings.json
.config/zed/keymap.json .config/aerospace/aerospace.toml .config/btop/btop.conf
.config/bat/config .config/lazygit/config.yml .config/atuin/config.toml
.config/direnv/direnv.toml .config/direnv/direnvrc .config/linearmouse/linearmouse.json'

DOTDIRS='.config/ghostty .config/kitty .config/alacritty .config/wezterm .config/nvim
.config/fish .config/tmux .config/zsh .zsh .hammerspoon .config/sketchybar
.config/skhd .config/yabai .config/zed/themes .config/opencode'

cap_dotfiles() {
  local f d n
  mkdir -p "$OUT/dotfiles"
  for f in $DOTFILES; do
    [ -L "$HOME/$f" ] && printf '%s -> %s\n' "$f" "$(readlink "$HOME/$f")" >>"$OUT/dotfiles/_symlinks.txt"
    copy_scrubbed "$HOME/$f" "dotfiles/$f"
  done
  for d in $DOTDIRS; do
    [ -L "$HOME/$d" ] && printf '%s -> %s\n' "$d" "$(readlink "$HOME/$d")" >>"$OUT/dotfiles/_symlinks.txt"
    copy_tree "$HOME/$d" "dotfiles/$d"
  done

  # Oh My Zsh: copy your own custom files, record plugins/themes as git URLs to re-clone.
  if [ -d "$HOME/.oh-my-zsh" ]; then
    for f in "$HOME"/.oh-my-zsh/custom/*.zsh; do [ -f "$f" ] && copy_scrubbed "$f" "dotfiles/.oh-my-zsh/custom/$(basename "$f")"; done
    for d in "$HOME"/.oh-my-zsh/custom/plugins/* "$HOME"/.oh-my-zsh/custom/themes/*; do
      [ -e "$d" ] || continue
      case "$(basename "$d")" in example|example.zsh-theme) continue ;; esac
      if [ -d "$d/.git" ] && have_real git; then
        printf '%s\t%s\n' "${d#"$HOME"/.oh-my-zsh/custom/}" "$(remote_url "$d")" >>"$OUT/dotfiles/_oh-my-zsh-custom.tsv"
      elif [ -f "$d" ]; then copy_scrubbed "$d" "dotfiles/.oh-my-zsh/custom/${d#"$HOME"/.oh-my-zsh/custom/}"
      fi
    done
  fi

  # Is there already a dotfiles system on this Mac?
  {
    [ -d "$HOME/.local/share/chezmoi" ] && echo "chezmoi: ~/.local/share/chezmoi"
    [ -d "$HOME/.local/share/yadm" ] && echo "yadm: ~/.local/share/yadm"
    for d in "$HOME/dotfiles" "$HOME/.dotfiles" "$HOME/.cfg"; do [ -d "$d" ] && echo "folder: $(tildify "$d")"; done
  } >"$OUT/dotfiles/_existing-dotfiles-setup.txt" 2>/dev/null
  [ -s "$OUT/dotfiles/_existing-dotfiles-setup.txt" ] || rm -f "$OUT/dotfiles/_existing-dotfiles-setup.txt"

  n=$(find "$OUT/dotfiles" -type f ! -name '_*' | wc -l | tr -d ' ')
  note "$n config files copied (secrets scrubbed)"
}

# ----------------------------------------------------------------- editors --

EDITORS='vscode|Code|Visual Studio Code.app|.vscode/extensions
cursor|Cursor|Cursor.app|.cursor/extensions
windsurf|Windsurf|Windsurf.app|.windsurf/extensions
vscodium|VSCodium|VSCodium.app|.vscode-oss/extensions
kiro|Kiro|Kiro.app|.kiro/extensions
antigravity|Antigravity|Antigravity.app|.antigravity/extensions'

cap_editors() {
  local found=""
  mkdir -p "$OUT/editors"
  printf '%s\n' "$EDITORS" | while IFS='|' read -r key dir appname extdir; do
    local user="$HOME/Library/Application Support/$dir/User" dest="editors/$key" n
    [ -d "$user" ] || [ -d "/Applications/$appname" ] || [ -d "$HOME/$extdir" ] || continue
    mkdir -p "$OUT/$dest"
    for f in settings.json keybindings.json tasks.json mcp.json; do copy_scrubbed "$user/$f" "$dest/$f"; done
    copy_tree "$user/snippets" "$dest/snippets"
    copy_tree "$user/profiles" "$dest/profiles"
    if [ -f "$HOME/$extdir/extensions.json" ]; then
      perl -MJSON::PP -e 'local $/; my $d = decode_json(<STDIN>); print "$_->{identifier}{id}\n" for @$d' \
        <"$HOME/$extdir/extensions.json" 2>>"$LOG" | sort -fu >"$OUT/$dest/extensions.txt"
    elif [ -d "$HOME/$extdir" ]; then
      ls -1 "$HOME/$extdir" | grep -v '^\.' | grep -v '^extensions.json$' |
        sed -E 's/-[0-9]+\.[0-9]+\.[0-9]+.*$//' | sort -fu >"$OUT/$dest/extensions.txt"
    fi
    n=$(count_lines "$OUT/$dest/extensions.txt")
    note "$appname: settings + $n extensions"
  done

  for d in "$HOME/Library/Application Support/Sublime Text/Packages/User" \
           "$HOME/Library/Application Support/Sublime Text 3/Packages/User"; do
    [ -d "$d" ] && { copy_tree "$d" "editors/sublime"; note "Sublime Text: user settings"; break; }
  done
  if [ -d "$HOME/Library/Application Support/JetBrains" ]; then
    ls -1 "$HOME/Library/Application Support/JetBrains" | grep -v -e '^consentOptions' -e '^bl$' -e '^crl$' \
      >"$OUT/editors/jetbrains-products.txt"
    note "JetBrains IDEs found (their settings sync through your JetBrains account)"
  fi
  [ -n "$found" ] || true
}

# --------------------------------------------------------- AI coding tools --

cap_ai() {
  local c="$HOME/.claude" d="$OUT/ai" f sub any=0
  mkdir -p "$d"

  if [ -d "$c" ] || have claude; then
    any=1
    for f in settings.json CLAUDE.md keybindings.json; do copy_scrubbed "$c/$f" "ai/claude-code/$f"; done
    for f in "$c"/*.sh "$c"/*.py "$c"/*.js; do [ -f "$f" ] && copy_scrubbed "$f" "ai/claude-code/$(basename "$f")"; done
    for sub in commands agents skills output-styles hooks; do copy_tree "$c/$sub" "ai/claude-code/$sub"; done
    for f in installed_plugins.json known_marketplaces.json; do copy_scrubbed "$c/plugins/$f" "ai/claude-code/plugins/$f"; done
    if [ -f "$HOME/.claude.json" ]; then
      mkdir -p "$d/claude-code"
      BS_FINDINGS="$FINDINGS" BS_LABEL="ai/claude-code/mcp-servers.json" perl "$MCP" "$HOME/.claude.json" claude 2>>"$LOG" |
        BS_FINDINGS="$FINDINGS" perl "$SCRUB" "ai/claude-code/mcp-servers.json" >"$d/claude-code/mcp-servers.json" 2>>"$LOG"
    fi
    have claude && claude --version >"$d/claude-code/version.txt" 2>>"$LOG"
    note "Claude Code: settings, CLAUDE.md, commands, agents, skills, MCP servers"
  fi

  mcp_copy() {  # mcp_copy <file> <rel>
    [ -f "$1" ] || return 0
    mkdir -p "$(dirname "$OUT/$2")"
    BS_FINDINGS="$FINDINGS" BS_LABEL="$2" perl "$MCP" "$1" 2>>"$LOG" |
      BS_FINDINGS="$FINDINGS" perl "$SCRUB" "$2" >"$OUT/$2" 2>>"$LOG"
  }

  if [ -d "$HOME/.codex" ]; then
    any=1; copy_scrubbed "$HOME/.codex/config.toml" "ai/codex/config.toml"
    copy_scrubbed "$HOME/.codex/AGENTS.md" "ai/codex/AGENTS.md"; copy_tree "$HOME/.codex/prompts" "ai/codex/prompts"
    note "Codex CLI: config and prompts"
  fi
  if [ -d "$HOME/.gemini" ]; then
    any=1; copy_scrubbed "$HOME/.gemini/settings.json" "ai/gemini/settings.json"
    copy_scrubbed "$HOME/.gemini/GEMINI.md" "ai/gemini/GEMINI.md"; copy_tree "$HOME/.gemini/commands" "ai/gemini/commands"
    note "Gemini CLI: settings and commands"
  fi
  if [ -d "$HOME/.cursor" ]; then
    any=1; mcp_copy "$HOME/.cursor/mcp.json" "ai/cursor/mcp.json"; copy_tree "$HOME/.cursor/rules" "ai/cursor/rules"
    note "Cursor: MCP servers and rules"
  fi
  if [ -d "$HOME/.codeium/windsurf" ]; then
    any=1; mcp_copy "$HOME/.codeium/windsurf/mcp_config.json" "ai/windsurf/mcp_config.json"
    copy_scrubbed "$HOME/.codeium/windsurf/memories/global_rules.md" "ai/windsurf/global_rules.md"
    note "Windsurf: MCP servers and global rules"
  fi
  if [ -d "$HOME/.continue" ]; then
    any=1; copy_scrubbed "$HOME/.continue/config.json" "ai/continue/config.json"
    copy_scrubbed "$HOME/.continue/config.yaml" "ai/continue/config.yaml"
  fi
  if [ -d "$HOME/.ollama/models/manifests" ]; then
    any=1
    find "$HOME/.ollama/models/manifests" -mindepth 3 -type f 2>/dev/null |
      awk -F/ '{print $(NF-1) ":" $NF}' | sort >"$d/ollama-models.txt"
    note "Ollama: $(count_lines "$d/ollama-models.txt") local models (re-downloaded later, not copied)"
  fi
  [ "$any" = 1 ] || note "no AI coding tools found"
}

# ------------------------------------------------------- dev environment --

cap_dev() {
  local d="$OUT/dev" f
  mkdir -p "$d"; f="$d/runtimes.txt"; : >"$f"
  ver() {  # ver <label> <command...>
    local label="$1"; shift
    have_real "$1" || return 0
    printf '%-12s %s\n' "$label" "$("$@" 2>&1 | head -n1)" >>"$f"
  }
  ver node node --version;     ver npm npm --version;       ver pnpm pnpm --version
  ver yarn yarn --version;     ver bun bun --version;       ver deno deno --version
  ver python3 python3 --version; ver uv uv --version;       ver pipx pipx --version
  ver pyenv pyenv --version;   ver conda conda --version;   ver ruby ruby --version
  ver go go version;           ver rustc rustc --version;   ver java java -version
  ver mise mise --version;     ver asdf asdf --version;     ver fnm fnm --version
  ver volta volta --version;   ver docker docker --version; ver colima colima version
  ver git git --version;       ver gh gh --version;         ver starship starship --version
  ver claude claude --version; ver codex codex --version;   ver gemini gemini --version

  { [ -d "${NVM_DIR:-$HOME/.nvm}/versions/node" ] && {
      echo "nvm node versions: $(ls -1 "${NVM_DIR:-$HOME/.nvm}/versions/node" | tr '\n' ' ')"
      [ -f "${NVM_DIR:-$HOME/.nvm}/alias/default" ] && echo "nvm default: $(cat "${NVM_DIR:-$HOME/.nvm}/alias/default")"; }
    have pyenv && echo "pyenv versions: $(pyenv versions --bare 2>/dev/null | tr '\n' ' ')"
    have pyenv && echo "pyenv global: $(pyenv global 2>/dev/null)"
    have rbenv && echo "rbenv versions: $(rbenv versions --bare 2>/dev/null | tr '\n' ' ')"
    have fnm && echo "fnm versions: $(fnm list 2>/dev/null | tr '\n' ' ')"
    have mise && { echo "mise:"; mise ls 2>/dev/null; }
    have rustup && echo "rust toolchains: $(rustup toolchain list 2>/dev/null | tr '\n' ' ')"
    have conda && { echo "conda envs:"; conda env list 2>/dev/null | grep -v '^#'; }
  } >>"$f" 2>>"$LOG"

  have npm  && npm ls -g --depth=0 >"$d/npm-global.txt" 2>>"$LOG"
  have pnpm && pnpm ls -g --depth=0 >"$d/pnpm-global.txt" 2>>"$LOG"
  [ -d "$HOME/.bun/install/global/node_modules" ] && ls -1 "$HOME/.bun/install/global/node_modules" | grep -v '^\.' >"$d/bun-global.txt"
  have pipx && pipx list --short >"$d/pipx.txt" 2>>"$LOG"
  have uv   && uv tool list >"$d/uv-tools.txt" 2>>"$LOG"
  have cargo && cargo install --list >"$d/cargo.txt" 2>>"$LOG"
  [ -d "$HOME/go/bin" ] && ls -1 "$HOME/go/bin" >"$d/go-bin.txt"
  for x in "$d"/*.txt; do [ -s "$x" ] || rm -f "$x"; done

  { echo "login shell: ${SHELL:-unknown}"
    [ -d "$HOME/.oh-my-zsh" ] && echo "oh-my-zsh: yes"
    [ -f "$HOME/.zshrc" ] && grep -E '^[[:space:]]*(ZSH_THEME|plugins)=' "$HOME/.zshrc"
    for x in antidote zinit zplug znap; do grep -qs "$x" "$HOME/.zshrc" && echo "zsh plugin manager: $x"; done
    have starship && echo "prompt: starship"
    [ -f "$HOME/.p10k.zsh" ] && echo "prompt: powerlevel10k"
  } >"$d/shell.txt" 2>>"$LOG"

  if crontab -l >/dev/null 2>&1; then
    crontab -l 2>/dev/null | BS_FINDINGS="$FINDINGS" perl "$SCRUB" "dev/crontab.txt" >"$d/crontab.txt" 2>>"$LOG"
  fi
  awk '!/^[[:space:]]*#/ && NF && $2 != "localhost" && $2 != "broadcasthost"' /etc/hosts >"$d/hosts-custom.txt" 2>/dev/null
  [ -s "$d/hosts-custom.txt" ] || rm -f "$d/hosts-custom.txt"

  note "$(count_lines "$f") tools and runtimes, shell: $(basename "${SHELL:-?}")"
}

# ---------------------------------------------------------- macOS settings --

# domain key   (only these are read; a raw dump of every preference would
# carry broken, machine-specific values to the new Mac)
SETTINGS='NSGlobalDomain AppleInterfaceStyle
NSGlobalDomain AppleInterfaceStyleSwitchesAutomatically
NSGlobalDomain AppleAccentColor
NSGlobalDomain AppleHighlightColor
NSGlobalDomain AppleShowAllExtensions
NSGlobalDomain AppleShowScrollBars
NSGlobalDomain AppleScrollerPagingBehavior
NSGlobalDomain AppleMiniaturizeOnDoubleClick
NSGlobalDomain AppleActionOnDoubleClick
NSGlobalDomain AppleWindowTabbingMode
NSGlobalDomain AppleKeyboardUIMode
NSGlobalDomain AppleICUForce24HourTime
NSGlobalDomain AppleMeasurementUnits
NSGlobalDomain AppleTemperatureUnit
NSGlobalDomain KeyRepeat
NSGlobalDomain InitialKeyRepeat
NSGlobalDomain ApplePressAndHoldEnabled
NSGlobalDomain NSAutomaticSpellingCorrectionEnabled
NSGlobalDomain NSAutomaticCapitalizationEnabled
NSGlobalDomain NSAutomaticPeriodSubstitutionEnabled
NSGlobalDomain NSAutomaticQuoteSubstitutionEnabled
NSGlobalDomain NSAutomaticDashSubstitutionEnabled
NSGlobalDomain NSAutomaticInlinePredictionEnabled
NSGlobalDomain NSTableViewDefaultSizeMode
NSGlobalDomain NSDocumentSaveNewDocumentsToCloud
NSGlobalDomain NSNavPanelExpandedStateForSaveMode
NSGlobalDomain NSWindowShouldDragOnGesture
NSGlobalDomain NSQuitAlwaysKeepsWindows
NSGlobalDomain com.apple.swipescrolldirection
NSGlobalDomain com.apple.trackpad.scaling
NSGlobalDomain com.apple.mouse.scaling
NSGlobalDomain com.apple.keyboard.fnState
NSGlobalDomain com.apple.sound.beep.feedback
NSGlobalDomain com.apple.springing.enabled
NSGlobalDomain com.apple.springing.delay
com.apple.dock autohide
com.apple.dock autohide-delay
com.apple.dock autohide-time-modifier
com.apple.dock tilesize
com.apple.dock largesize
com.apple.dock magnification
com.apple.dock orientation
com.apple.dock mineffect
com.apple.dock minimize-to-application
com.apple.dock show-recents
com.apple.dock show-process-indicators
com.apple.dock static-only
com.apple.dock launchanim
com.apple.dock mru-spaces
com.apple.dock expose-group-apps
com.apple.dock showhidden
com.apple.dock wvous-tl-corner
com.apple.dock wvous-tl-modifier
com.apple.dock wvous-tr-corner
com.apple.dock wvous-tr-modifier
com.apple.dock wvous-bl-corner
com.apple.dock wvous-bl-modifier
com.apple.dock wvous-br-corner
com.apple.dock wvous-br-modifier
com.apple.finder AppleShowAllFiles
com.apple.finder ShowPathbar
com.apple.finder ShowStatusBar
com.apple.finder FXPreferredViewStyle
com.apple.finder FXDefaultSearchScope
com.apple.finder FXEnableExtensionChangeWarning
com.apple.finder FXRemoveOldTrashItems
com.apple.finder NewWindowTarget
com.apple.finder NewWindowTargetPath
com.apple.finder _FXShowPosixPathInTitle
com.apple.finder _FXSortFoldersFirst
com.apple.finder _FXSortFoldersFirstOnDesktop
com.apple.finder ShowExternalHardDrivesOnDesktop
com.apple.finder ShowHardDrivesOnDesktop
com.apple.finder ShowRemovableMediaOnDesktop
com.apple.finder ShowMountedServersOnDesktop
com.apple.finder ShowRecentTags
com.apple.finder WarnOnEmptyTrash
com.apple.finder FXICloudDriveDesktop
com.apple.finder FXICloudDriveDocuments
com.apple.screencapture location
com.apple.screencapture type
com.apple.screencapture disable-shadow
com.apple.screencapture show-thumbnail
com.apple.screencapture include-date
com.apple.AppleMultitouchTrackpad Clicking
com.apple.AppleMultitouchTrackpad TrackpadThreeFingerDrag
com.apple.AppleMultitouchTrackpad TrackpadRightClick
com.apple.AppleMultitouchTrackpad TrackpadCornerSecondaryClick
com.apple.AppleMultitouchTrackpad FirstClickThreshold
com.apple.AppleMultitouchTrackpad SecondClickThreshold
com.apple.AppleMultitouchTrackpad ActuateDetents
com.apple.AppleMultitouchTrackpad ForceSuppressed
com.apple.driver.AppleBluetoothMultitouch.trackpad Clicking
com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadThreeFingerDrag
com.apple.driver.AppleBluetoothMultitouch.trackpad TrackpadRightClick
com.apple.menuextra.clock ShowSeconds
com.apple.menuextra.clock ShowDate
com.apple.menuextra.clock ShowDayOfWeek
com.apple.menuextra.clock ShowAMPM
com.apple.menuextra.clock Show24Hour
com.apple.menuextra.clock IsAnalog
com.apple.WindowManager GloballyEnabled
com.apple.WindowManager EnableStandardClickToShowDesktop
com.apple.WindowManager EnableTiledWindowMargins
com.apple.WindowManager EnableTilingByEdgeDrag
com.apple.WindowManager EnableTopTilingByEdgeDrag
com.apple.WindowManager EnableTilingOptionAccelerator
com.apple.WindowManager StandardHideWidgets
com.apple.WindowManager StageManagerHideWidgets
com.apple.spaces spans-displays
com.apple.desktopservices DSDontWriteNetworkStores
com.apple.desktopservices DSDontWriteUSBStores
com.apple.HIToolbox AppleFnUsageType
com.apple.TextEdit RichText
com.apple.Terminal Default Window Settings
com.apple.Terminal Startup Window Settings
com.apple.universalaccess reduceMotion
com.apple.universalaccess reduceTransparency'

# Utility apps whose whole preference file is worth carrying over.
APP_PREFS='com.googlecode.iterm2 com.apple.Terminal com.knollsoft.Rectangle com.knollsoft.Hookshot
com.lwouis.alt-tab-macos com.jordanbaird.Ice com.surteesstudios.Bartender com.crowdcafe.windowmagnet
com.manytricks.Moom org.p0deje.Maccy com.if.Amphetamine eu.exelban.Stats com.mowglii.ItsycalApp
com.raycast.macos com.runningwithcrayons.Alfred-Preferences com.pilotmoon.scroll-reverser com.caldis.Mos
com.superultra.Homerow com.mizage.Divvy com.amethyst.Amethyst com.sindresorhus.Dato'

cap_macos() {
  local d="$OUT/macos" tsv n=0 dom
  mkdir -p "$d/app-prefs"; tsv="$d/settings.tsv"
  printf 'domain\tkey\ttype\tvalue\n' >"$tsv"
  printf '%s\n' "$SETTINGS" | while read -r domain key; do
    local val typ
    val=$(defaults read "$domain" "$key" 2>/dev/null) || continue
    typ=$(defaults read-type "$domain" "$key" 2>/dev/null | awk '{print $NF}')
    case "$typ" in array|dictionary) val="(see raw export)" ;; esac
    printf '%s\t%s\t%s\t%s\n' "$domain" "$key" "$typ" "$(printf '%s' "$val" | tr '\n\t' '  ')" >>"$tsv"
  done

  # Dock: apps and folders, in order.
  defaults read com.apple.dock persistent-apps 2>/dev/null |
    perl -ne 'if (/"_CFURLString" = "([^"]+)"/) { my $u = $1; $u =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge; $u =~ s{^file://}{}; $u =~ s{/$}{}; print "$u\n" }' >"$d/dock-apps.txt"
  defaults read com.apple.dock persistent-others 2>/dev/null |
    perl -ne 'if (/"_CFURLString" = "([^"]+)"/) { my $u = $1; $u =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge; $u =~ s{^file://}{}; $u =~ s{/$}{}; print "$u\n" }' >"$d/dock-folders.txt"

  # Default browser and mail app.
  defaults read com.apple.LaunchServices/com.apple.launchservices.secure LSHandlers 2>/dev/null |
    perl -0777 -ne 'for my $b (split /\}\s*,?/) { if ($b =~ /LSHandlerURLScheme = "?(https|mailto)"?;/) { my $s = $1; print "$s\t$1\n" if $b =~ /LSHandlerRoleAll = "([^"]+)"/ } }' \
    >"$d/default-apps.tsv"

  defaults find NSUserKeyEquivalents >"$d/custom-keyboard-shortcuts.txt" 2>/dev/null
  defaults read com.apple.HIToolbox AppleEnabledInputSources >"$d/input-sources.txt" 2>/dev/null
  pmset -g custom >"$d/power.txt" 2>/dev/null
  ls -1 "$HOME/Library/Fonts" >"$d/fonts-yours.txt" 2>/dev/null
  ls -1 /Library/Fonts >"$d/fonts-added-for-all-users.txt" 2>/dev/null
  for x in "$d"/*.txt "$d"/*.tsv; do [ -s "$x" ] || rm -f "$x"; done

  for dom in $APP_PREFS; do
    defaults read "$dom" >/dev/null 2>&1 || continue
    if defaults export "$dom" "$WORK/prefs.plist" 2>>"$LOG" && plutil -convert xml1 "$WORK/prefs.plist" 2>>"$LOG"; then
      copy_scrubbed "$WORK/prefs.plist" "macos/app-prefs/$dom.plist" 4194304
      n=$((n + 1))
    fi
  done
  copy_tree "$HOME/Library/Application Support/iTerm2/DynamicProfiles" "macos/iterm2-dynamic-profiles"
  rmdir "$d/app-prefs" 2>/dev/null

  note "$(rows "$tsv") system settings, $(count_lines "$d/dock-apps.txt") Dock apps, $n app preference files"
}

# ---------------------------------------------------------------- your data --

human_kb() { awk '{k=$1; if (k>=1048576) printf "%.1f GB\n", k/1048576; else if (k>=1024) printf "%.0f MB\n", k/1024; else printf "%d KB\n", k}'; }

cap_data() {
  local d="$OUT/data" item kb label args n
  mkdir -p "$d"
  note "macOS may ask Terminal for access to Desktop, Documents and Downloads; allow it so the sizes are right"

  printf 'size_kb\tsize\tfolder\n' >"$d/home-folders.tsv"
  for item in "$HOME"/*; do
    [ -e "$item" ] || continue
    [ "$item" = "$HOME/Library" ] && continue
    kb=$(du -sk "$item" 2>/dev/null | cut -f1)
    printf '%s\t%s\t%s\n' "${kb:-0}" "$(echo "${kb:-0}" | human_kb)" "$(tildify "$item")"
  done | sort -t "$(printf '\t')" -k1,1nr >>"$d/home-folders.tsv"

  if [ -d "$HOME/Downloads" ]; then
    printf 'age\titems\tsize\n' >"$d/downloads-by-age.tsv"
    for spec in "last 3 months|-mtime -90" "3 to 12 months|-mtime +89 -mtime -365" "over a year|-mtime +364"; do
      label=${spec%%|*}; args=${spec#*|}
      # shellcheck disable=SC2086
      n=$(find "$HOME/Downloads" -mindepth 1 -maxdepth 1 $args 2>/dev/null | wc -l | tr -d ' ')
      # shellcheck disable=SC2086
      kb=$(find "$HOME/Downloads" -mindepth 1 -maxdepth 1 $args -exec du -sk {} + 2>/dev/null | awk '{s+=$1} END {print s+0}')
      printf '%s\t%s\t%s\n' "$label" "$n" "$(echo "$kb" | human_kb)" >>"$d/downloads-by-age.tsv"
    done
  fi

  printf 'size\tfile\n' >"$d/files-over-1gb.tsv"
  find "$HOME" \( -path "$HOME/Library" -o -path "$HOME/.Trash" -o -name node_modules -o -name '*.photoslibrary' \) -prune \
       -o -type f -size +1G -print 2>/dev/null | head -n 100 |
  while IFS= read -r f; do
    kb=$(du -sk "$f" 2>/dev/null | cut -f1)
    printf '%s\t%s\n' "$(echo "${kb:-0}" | human_kb)" "$(tildify "$f")"
  done >>"$d/files-over-1gb.tsv"

  {
    echo "# Cloud folders on this Mac (these re-sync on the new Mac after you sign in; no copying needed)"
    [ -d "$HOME/Library/Mobile Documents/com~apple~CloudDocs" ] && echo "iCloud Drive: on"
    [ -e "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Desktop" ] && echo "iCloud Desktop & Documents sync: probably on"
    for item in "$HOME"/Library/CloudStorage/*; do [ -e "$item" ] && echo "$(basename "$item")"; done
    [ -d "$HOME/Dropbox" ] && echo "Dropbox: ~/Dropbox"
    for item in "$HOME"/Pictures/*.photoslibrary; do
      [ -e "$item" ] && echo "Photos library: $(tildify "$item") ($(du -sk "$item" 2>/dev/null | cut -f1 | human_kb))"
    done
  } >"$d/cloud-and-photos.txt" 2>/dev/null

  if have dscl; then
    dscl . list /Users UniqueID 2>/dev/null | awk '$2 >= 500 {print $1}' |
      while read -r u; do printf '%s\t%s\n' "$u" "$(dscl . read "/Users/$u" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"; done \
      >"$d/user-accounts.tsv"
  fi

  note "home folder: $(awk -F'\t' 'NR > 1 {s+=$1} END {print s+0}' "$d/home-folders.tsv" | human_kb) outside Library; $(rows "$d/files-over-1gb.tsv") files over 1 GB"
}

# ------------------------------------------------------------------- repos --

cap_repos() {
  local tsv="$OUT/repos.tsv" risky
  if ! have_real git; then note "git isn't available here; skipped"; return 0; fi
  printf 'status\tpath\tremote\tbranch\tuncommitted_files\tunpushed_commits\tstashes\n' >"$tsv"
  find "$HOME" -maxdepth 6 \( -path "$HOME/Library" -o -path "$HOME/.Trash" -o -name node_modules -o -name .cache \
       -o -name .npm -o -name .cargo -o -name .rustup -o -name .nvm -o -name .pyenv -o -name .oh-my-zsh -o -name .vscode \
       -o -name .cursor -o -name .local -o -name Pods -o -name vendor -o -name .venv -o -name venv -o -name '*.photoslibrary' \) -prune \
       -o -name .git -prune -print 2>/dev/null |
  while IFS= read -r g; do
    local repo remote r branch dirty unpushed stash status
    repo=$(dirname "$g")
    gitq() { git --no-optional-locks -C "$repo" "$@" 2>/dev/null; }
    remote=$(remote_url "$repo")
    if [ -z "$remote" ]; then r=$(gitq remote | head -n1); [ -n "$r" ] && remote=$(remote_url "$repo" "$r"); fi
    branch=$(gitq rev-parse --abbrev-ref HEAD)
    dirty=$(gitq status --porcelain | wc -l | tr -d ' ')
    if [ -n "$remote" ]; then unpushed=$(gitq rev-list --count --branches --not --remotes); else unpushed=$(gitq rev-list --count --branches); fi
    stash=$(gitq stash list | wc -l | tr -d ' ')
    if [ -z "$remote" ] && [ "${unpushed:-0}" -gt 0 ]; then status="NO-REMOTE"
    elif [ "${dirty:-0}" -gt 0 ] || [ "${unpushed:-0}" -gt 0 ] || [ "${stash:-0}" -gt 0 ]; then status="UNSAVED-WORK"
    else status="safe"; fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$status" "$(tildify "$repo")" "${remote:--}" "${branch:--}" "${dirty:-0}" "${unpushed:-0}" "${stash:-0}"
  done | sort >>"$tsv"
  risky=$(awk -F'\t' 'NR > 1 && $1 != "safe"' "$tsv" | wc -l | tr -d ' ')
  note "$(rows "$tsv") git repos; $risky have work that isn't on GitHub yet"
}

# ----------------------------------------------------------------- summary --

write_summary() {
  local s="$OUT/SUMMARY.md" apps
  apps="$OUT/apps/applications.tsv"
  {
    echo "# Capture of $(grep '^computer_name:' "$OUT/system.txt" 2>/dev/null | cut -d' ' -f2-)"
    echo
    echo "Taken $(date '+%-d %b %Y, %H:%M') by basestation capture $VERSION. $(grep '^macos:' "$OUT/system.txt" | cut -d' ' -f2-) on $(grep '^model:' "$OUT/system.txt" | cut -d' ' -f2-)."
    echo
    echo "## At a glance"
    echo
    echo "| | |"
    echo "|---|---|"
    if [ -f "$apps" ]; then
      echo "| Apps | $(rows "$apps") total: $(awk -F'\t' 'NR > 1 {c[$1]++} END {for (k in c) printf "%s %d, ", k, c[k]}' "$apps" | sed 's/, $//') |"
      echo "| Apps not opened in a year | $(count_lines "$OUT/apps/not-opened-in-a-year.tsv") (candidates to leave behind) |"
      echo "| Apps that need Apple Silicon | $(count_lines "$OUT/apps/apple-silicon-only.tsv") (won't run on an Intel Mac) |"
    fi
    [ -f "$OUT/brew/Brewfile" ] && echo "| Homebrew | $(count_lines "$OUT/brew/formulae-you-installed.txt") command-line tools you installed, $(count_lines "$OUT/brew/casks.txt") apps |"
    [ -d "$OUT/dotfiles" ] && echo "| Config files | $(find "$OUT/dotfiles" -type f ! -name '_*' | wc -l | tr -d ' ') copied, secrets scrubbed |"
    for e in "$OUT"/editors/*/; do [ -d "$e" ] && echo "| Editor: $(basename "$e") | $(count_lines "$e/extensions.txt") extensions + settings |"; done
    for a in "$OUT"/ai/*/; do [ -d "$a" ] && echo "| AI tool: $(basename "$a") | $(find "$a" -type f | wc -l | tr -d ' ') files |"; done
    [ -f "$OUT/macos/settings.tsv" ] && echo "| macOS settings | $(rows "$OUT/macos/settings.tsv") captured, Dock has $(count_lines "$OUT/macos/dock-apps.txt") apps |"
    [ -f "$OUT/repos.tsv" ] && echo "| Git repos | $(rows "$OUT/repos.tsv") found, $(awk -F'\t' 'NR > 1 && $1 != "safe"' "$OUT/repos.tsv" | wc -l | tr -d ' ') with work not on GitHub |"
    echo "| Secrets found and removed | $(count_lines "$FINDINGS") |"
    echo

    if [ -f "$OUT/repos.tsv" ] && awk -F'\t' 'NR > 1 && $1 != "safe" {f=1} END {exit !f}' "$OUT/repos.tsv"; then
      echo "## Before you wipe this Mac: work that isn't on GitHub"
      echo
      echo "| Repo | Problem |"
      echo "|---|---|"
      awk -F'\t' 'NR > 1 && $1 != "safe" {
        p = ""; if ($1 == "NO-REMOTE") p = "no remote; only exists on this Mac"
        if ($5 > 0) p = p (p ? "; " : "") $5 " uncommitted file" ($5 > 1 ? "s" : "")
        if ($6 > 0 && $1 != "NO-REMOTE") p = p (p ? "; " : "") $6 " unpushed commit" ($6 > 1 ? "s" : "")
        if ($7 > 0) p = p (p ? "; " : "") $7 " stash" ($7 > 1 ? "es" : "")
        printf "| `%s` | %s |\n", $2, p }' "$OUT/repos.tsv"
      echo
    fi

    if [ -f "$OUT/data/home-folders.tsv" ]; then
      echo "## Your files"
      echo
      echo "| Folder | Size |"
      echo "|---|---|"
      awk -F'\t' 'NR > 1 && NR <= 16 {printf "| `%s` | %s |\n", $3, $2}' "$OUT/data/home-folders.tsv"
      echo
      if [ -f "$OUT/data/downloads-by-age.tsv" ]; then
        echo "Downloads by age: $(awk -F'\t' 'NR > 1 {printf "%s: %s items (%s); ", $1, $2, $3}' "$OUT/data/downloads-by-age.tsv" | sed 's/; $//')."
        echo
      fi
      grep -v '^#' "$OUT/data/cloud-and-photos.txt" 2>/dev/null | sed 's/^/- /'
      echo
    fi

    if [ -s "$FINDINGS" ]; then
      echo "## Secrets to move into Bitwarden"
      echo
      echo "These were in your config files. Their values were removed from this capture; only the names are listed."
      echo
      sort -u "$FINDINGS" | awk -F'\t' '{printf "- `%s`: %s\n", $1, $2}'
      echo
    fi

    if [ -s "$SKIPPED" ] || [ -n "$FAILED_SECTIONS" ]; then
      echo "## Not captured"
      echo
      [ -s "$SKIPPED" ] && awk -F'\t' '{printf "- `%s`: %s\n", $1, $2}' "$SKIPPED"
      [ -n "$FAILED_SECTIONS" ] && printf '%s' "$FAILED_SECTIONS" | sed 's/$/ (partly; see capture.log)/'
      echo
    fi
  } >"$s"
}

# -------------------------------------------------------------------- push --

push_capture() {  # push_capture <dir> <owner/repo>
  local src="$1" repo="$2" code vis tmp name
  case "$repo" in */*) ;; *) die "--push needs OWNER/REPO, for example you/basestation-profile" ;; esac
  [ -d "$src" ] || die "No capture folder at $src"
  name=$(basename "$src"); name=${name#basestation-capture-}
  printf '\n%s→ Sending the capture to %s%s\n' "$BOLD" "$repo" "$RST"

  # Guardrail: if GitHub shows this repo to someone who isn't signed in, it's public. Refuse.
  code=$(curl -s -o /dev/null -w '%{http_code}' "https://api.github.com/repos/$repo" 2>/dev/null)
  case "$code" in
    200) die "$repo is public. A capture holds personal details; push it only to a private repo." ;;
    404) ;;  # private, or doesn't exist: the clone below tells us which
    *)   die "Couldn't reach GitHub to check that $repo is private (HTTP $code). Nothing was sent." ;;
  esac
  if have gh && gh auth status >/dev/null 2>&1; then
    vis=$(gh repo view "$repo" --json visibility --jq .visibility 2>/dev/null)
    [ "$vis" = "PRIVATE" ] || die "$repo isn't private (GitHub says: ${vis:-not found}). Nothing was sent."
  fi

  tmp=$(mktemp -d "${TMPDIR:-/tmp}/basestation-push.XXXXXX")
  if have gh && gh auth status >/dev/null 2>&1; then
    gh repo clone "$repo" "$tmp/profile" -- --quiet >>"$LOG" 2>&1 || die "Couldn't clone $repo with gh."
  else
    git clone --quiet "https://github.com/$repo.git" "$tmp/profile" >>"$LOG" 2>&1 ||
      die "Couldn't clone $repo. Sign in first with: gh auth login"
  fi
  mkdir -p "$tmp/profile/captures"
  rm -rf "$tmp/profile/captures/$name"
  cp -R "$src" "$tmp/profile/captures/$name"
  (
    cd "$tmp/profile" || exit 1
    git add captures >/dev/null
    git -c user.name="${GIT_AUTHOR_NAME:-basestation}" -c user.email="${GIT_AUTHOR_EMAIL:-basestation@localhost}" \
      commit --quiet -m "capture: $name" || exit 1
    if git rev-parse --verify --quiet origin/HEAD >/dev/null || git ls-remote --exit-code --heads origin >/dev/null 2>&1; then
      git push --quiet origin HEAD
    else
      git push --quiet origin HEAD:refs/heads/main
    fi
  ) >>"$LOG" 2>&1 || { rm -rf "$tmp"; die "Push failed; see $LOG"; }
  rm -rf "$tmp"
  say "   ${GRN}✓${RST} Pushed to https://github.com/$repo/tree/HEAD/captures/$name"
}

# -------------------------------------------------------------------- main --

if [ "$(uname -s)" != "Darwin" ] && [ -z "${BASESTATION_ALLOW_ANY_OS:-}" ]; then
  die "This capture is for macOS."
fi

if [ -n "$FROM" ]; then
  [ -n "$PUSH_REPO" ] || die "--from only makes sense with --push OWNER/REPO"
  LOG="$FROM/capture.log"
  push_capture "$FROM" "$PUSH_REPO"
  exit 0
fi

umask 077
MAC_NAME=$( (scutil --get ComputerName 2>/dev/null || hostname -s 2>/dev/null) | tr -cs 'A-Za-z0-9' '-' | sed 's/^-*//; s/-*$//')
[ -n "$MAC_NAME" ] || MAC_NAME="mac"
[ -n "$OUT" ] || OUT="$HOME/basestation-capture-$MAC_NAME-$(date +%Y-%m-%d)"
[ -e "$OUT" ] && OUT="$OUT-$(date +%H%M%S)"
mkdir -p "$OUT" || die "Can't create $OUT"
OUT=$(cd "$OUT" && pwd)
LOG="$OUT/capture.log"; FINDINGS="$OUT/secrets-found.tsv"; SKIPPED="$OUT/not-captured.tsv"
: >"$FINDINGS"; : >"$SKIPPED"
echo "basestation capture $VERSION, $(date)" >"$LOG"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/basestation.XXXXXX") || die "Can't create a temp folder"
trap 'rm -rf "$WORK"' EXIT
have perl || die "perl is missing, so secrets can't be scrubbed. Nothing was captured."
write_helpers

BREW=""
for b in "$(command -v brew 2>/dev/null)" /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [ -n "$b" ] && [ -x "$b" ]; then BREW="$b"; break; fi
done

START=$(date +%s)
say "${BOLD}basestation capture $VERSION${RST}"
say "${DIM}Read-only. Writing to $(tildify "$OUT")${RST}"

section "This Mac"            cap_system
section "Homebrew"            cap_homebrew
section "Apps"                cap_apps
section "Config files"        cap_dotfiles
section "Editors"             cap_editors
section "AI coding tools"     cap_ai
section "Dev tools"           cap_dev
section "macOS settings"      cap_macos
if [ "$QUICK" = 0 ]; then
  section "Your files (sizes)" cap_data
  section "Git repos"          cap_repos
else
  say ""; note "--quick: skipped folder sizes and the git repo scan"
fi

CURRENT="final check"
sweep() {  # last line of defence: rescan every text file in the capture for token shapes
  find "$OUT" -type f ! -name 'secrets-found.tsv' ! -name 'not-captured.tsv' | while IFS= read -r f; do
    grep -Iq . "$f" 2>/dev/null || continue
    BS_FINDINGS="$FINDINGS" perl "$SCRUB" --sweep "${f#"$OUT"/}" <"$f" >"$WORK/sweep" 2>>"$LOG" &&
      ! cmp -s "$f" "$WORK/sweep" && cat "$WORK/sweep" >"$f"
  done
}
sweep
CURRENT="summary"
write_summary
find "$OUT" -type f -empty -delete 2>/dev/null
find "$OUT" -type d -empty -delete 2>/dev/null

say ""
say "${GRN}✓ Done in $(( $(date +%s) - START ))s.${RST} Start with $(tildify "$OUT")/SUMMARY.md"
if [ -s "$FINDINGS" ]; then
  say "  $(count_lines "$FINDINGS") secrets were found in config files and left out. SUMMARY.md lists them by name."
fi

if [ -n "$PUSH_REPO" ]; then
  push_capture "$OUT" "$PUSH_REPO"
else
  say ""
  say "To send it to your private profile repo:"
  say "  bash $0 --push OWNER/basestation-profile --from \"$OUT\""
fi
