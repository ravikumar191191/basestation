# basestation

Make a fresh Mac feel like your old one: apps, dev tools, settings, AI-coding setup and files, from one command, without carrying over years of clutter.

```
 OLD MAC                     YOU (+ Claude)                 NEW MAC
┌──────────────┐  capture   ┌──────────────────┐  restore  ┌──────────────┐
│ capture.sh   │──────────▶ │ private profile  │─────────▶ │ restore.sh   │──▶ doctor
│ (read-only)  │            │ repo: curate     │           │ one command  │   (verify)
└──────────────┘            └──────────────────┘           └──────────────┘
```

**Status:** v0.2. All three steps are built and tested on fake data. The first real run will be on a Mac.

| Script | Runs on | Does |
|---|---|---|
| [`capture.sh`](capture.sh) | Old Mac | Read-only inventory, secrets scrubbed |
| [`curate.sh`](curate.sh) | Anywhere | Applies the rules and writes `REVIEW.md`, the plan in plain English |
| [`restore.sh`](restore.sh) | New Mac | Sets it up. Can preview with `--dry-run`, safe to rerun, checks itself with `--doctor` |

## Why not just use Migration Assistant?

Migration Assistant copies *everything*: six years of apps you never open, broken launch agents, old Intel binaries. Basestation brings what you choose, based on real usage data ("you haven't opened this in 14 months"). It also treats your AI coding setup, dev tools and secrets properly. The reasoning behind every choice is in [DECISIONS.md](DECISIONS.md).

## Step 1: capture your old Mac

Download it, read it (it's short and commented), then run it:

```bash
curl -fsSL https://raw.githubusercontent.com/ravikumar191191/basestation/main/capture.sh -o capture.sh
```

```bash
bash capture.sh
```

It takes 2–10 minutes and writes a folder to your home directory. Start with `SUMMARY.md` inside it. To send the capture to your **private** profile repo:

```bash
bash capture.sh --push ravikumar191191/basestation-profile --from ~/basestation-capture-<mac>-<date>
```

macOS may ask Terminal for access to Desktop, Documents and Downloads (to measure folder sizes) and to control System Events (to list login items). Both are optional. Say no and those parts are skipped.

## Step 2: curate

```bash
bash curate.sh path/to/capture path/to/basestation-profile --target intel
```

`--target` is the **new** Mac's processor: `intel` or `apple-silicon`. Read `REVIEW.md`: what installs, what's left behind and why, what might not run, which secrets you'll be asked for, and what happens to each folder. To change anything, add a line to `overrides.txt` (`keep: Zoom`, `drop: Figma`, `folder: Movies copy`) and run curate again. Commit and push the profile.

## Step 3: restore on the new Mac

```bash
curl -fsSL https://raw.githubusercontent.com/ravikumar191191/basestation/main/restore.sh -o restore.sh
```

```bash
bash restore.sh --dry-run --profile ravikumar191191/basestation-profile
```

```bash
bash restore.sh --profile ravikumar191191/basestation-profile
```

Every sign-in and question comes first, in about 15 minutes. Then it says **"You can walk away now"** and installs on its own. It ends with a guided sign-in checklist and a report. Rerun it any time: finished steps are skipped. `--only STEP` reruns one step, `--list` shows progress, and `--doctor` checks this Mac against the profile.

On an **Intel** Mac, dev tools come ready-built through [mise](https://mise.jdx.dev), because Homebrew no longer builds Intel packages for new versions. Anything that would have to compile is skipped and listed for you, never started silently. See [DECISIONS.md, section J](DECISIONS.md#j-the-new-mac-is-intel-).

### What capture records

| Area | What |
|---|---|
| Apps | Every app, where it came from (App Store, Homebrew or downloaded), **when you last opened it**, and which processors it runs on |
| Homebrew | A `Brewfile` you can reinstall from, plus which tools you installed yourself and which came in as dependencies |
| Config files | `.zshrc`, `.gitconfig`, `.ssh/config`, terminal, prompt and editor configs, Oh My Zsh plugins, and more. Secrets are scrubbed |
| Editors | VS Code, Cursor, Windsurf, Zed and Sublime: settings, keybindings, snippets, extensions |
| AI tools | Claude Code (settings, `CLAUDE.md`, commands, agents, skills, MCP servers), Codex, Gemini, Cursor, Windsurf, Ollama models |
| Dev tools | Node, Python, Go, Rust and others, version managers, global packages, shell setup, crontab |
| macOS | About 110 chosen settings, Dock order, default browser, fonts, input sources, custom shortcuts, utility-app preferences |
| Your files | Size of every folder, files over 1 GB, Downloads by age, what's already in iCloud, Drive or Dropbox |
| Git repos | Every repo, and which have **uncommitted or unpushed work** that would be lost in a wipe |

### What capture never does

- Change anything outside its own output folder.
- Read passwords, SSH keys, Keychain, browser data, Mail, Messages, Photos content or serial numbers.
- Keep a secret. Config files go through a secret scrubber, then a second pass rescans the whole capture. Files containing private keys are skipped, not scrubbed.
- Push to a public repo. `--push` checks with GitHub first and refuses if anyone can see the repo, or if it can't check.

## Two repos

| Repo | Visibility | Holds |
|---|---|---|
| `basestation` (this one) | Public | The tool and the product decisions |
| `basestation-profile` | **Private** | Your captures, curated app list, config files and settings |

Secrets are in neither. They live in Bitwarden.

## License

MIT
