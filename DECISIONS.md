# Basestation: product decisions

**Status:** v0.2, approved ("go") with the changes below · **Owner:** you (product) · **Build:** Claude

Basestation makes a fresh Mac feel like your old one: same apps, tools, settings, AI-coding setup and files. You run one command, and it doesn't carry over years of clutter.

**How to review:** each decision has an ID. Reply with something like "B2: make it 6 months" or "F4: merge Downloads instead". If you say nothing about a decision, it stands.

| Mark | Meaning |
|---|---|
| ✅ | You already decided this |
| 🟡 | My recommendation; please confirm or change |
| ❓ | I need your answer (see [Open questions](#open-questions)) |
| 🔁 | Changed after your answers (old Mac stays, new Mac is Intel) |

---

## The problem

You're moving from your old Mac (Apple Silicon) to the base laptop you'll use most: an **Intel** Mac that has been switched off for six months. The old Mac stays as your wife's interview-prep machine. Your account stays on it but won't be used. Setting it up by hand means a day of remembering what you had, reinstalling, logging in and re-tweaking settings. Some things get forgotten and you only notice weeks later. The worst outcome is wiping the old Mac with work that only existed there.

**Who it's for:** you first. It's also a public tool anyone moving between Macs could use, and a project you can walk through in an interview.

## What "done" looks like

| Metric | Target |
|---|---|
| Your hands-on time on the new Mac | ≤ 20 min |
| Time until you can work (browser, Bitwarden, terminal, Claude Code in a cloned repo) | ≤ 30 min |
| Time until fully set up | ≤ 2 h, mostly unattended |
| Work lost | Zero: no repo with unpushed work, every chosen folder verified before the wipe |
| Running it a second time | Changes nothing |

## Principles

1. **Capture is simple, curation is human, restore is predictable.** The old Mac only reports facts. You and I decide what to keep. The new Mac just applies the decisions.
2. **Copy the old setup first, upgrade second.** v1 makes the new Mac feel like the old one. Better tools are offered as a separate opt-in list, never slipped in.
3. **A chosen list, not a full copy.** We bring what you choose, not everything that has piled up.
4. **Secrets never touch git,** not even the private repo. They live in Bitwarden.
5. **Get the human steps done first.** Every sign-in and prompt happens in the first ~10 minutes, then it runs unattended.
6. **Safe to rerun.** A second run changes nothing. If it crashes or restarts, it continues where it stopped.

---

## A. Overall design

| ID | Decision | Why |
|---|---|---|
| A1 ✅ | Mac → Mac only in v1. | Both laptops are Macs. Windows and Linux would double the work for no gain. |
| A2 ✅ | Two repos. The public `basestation` repo holds the tool and these decisions. The private `basestation-profile` repo holds your data. | You can show the tool in an interview without exposing your machine. It also keeps the tool reusable by anyone. |
| A3 🟡 | Four steps: **Capture** (old Mac, read-only) → **Curate** (you + me, in the private repo) → **Restore** (new Mac, one command) → **Doctor** (check that it all worked, any time). | Separates collecting facts from deciding what to keep. Nothing installs until you've approved the list. |
| A4 🟡 | Written in plain bash, using Homebrew's built-in install-from-a-list feature (Brewfile). No Ansible, no Nix. | Runs on a brand-new Mac with nothing installed, and anyone can read it. Trade-off: Nix is more rigorous but too much to maintain for one person. |
| A5 🟡 | The profile is kept up to date. Rerun capture any time to refresh it, so the next laptop is a one-hour job. | It's used again with every new laptop, not just once. |

## B. Apps and tools

| ID | Decision | Why |
|---|---|---|
| B1 🔁 | Homebrew installs apps. Command-line tools mostly come through mise (see J1). For App Store apps, restore opens each app's page and you click Get. Anything else becomes a checklist item. | `mas` (the command-line App Store tool) can't sign in on recent macOS, and on Intel it would have to compile. One click per app is more reliable. |
| B2 🟡 | **Curate by usage.** Capture records when you last opened each app. Anything you haven't opened in 12 months is marked "leave behind" by default, and you can override it. | Real usage data beats trying to remember. This is where most of the clutter is. |
| B3 🟡 | **Essentials first.** About 8 apps you need to work install first, in about 10 minutes: Bitwarden, browser, terminal, editor, Claude Code, Slack and similar. You can start working while everything else installs. | Your first half hour is spent working, not waiting. |
| B4 🔁 | *Replaced by section J*: the new Mac is Intel, so the question is which apps *can't* run on it. | |

## C. Shell, dev tools and AI coding (the vibe-coding station)

| ID | Decision | Why |
|---|---|---|
| C1 🟡 | Config files (dotfiles such as `.zshrc` and `.gitconfig`) are linked from the private repo, not copied. Anything they replace is backed up first. | A change you make on the new Mac is one commit away from being saved for the next one. |
| C2 🔁 | Same shell, prompt and config as the old Mac. **One exception, forced by Intel:** language versions (Node, Python, Go and so on) come through `mise`, which replaces nvm and pyenv. pyenv compiles Python from source, which takes a long time on Intel; mise downloads it ready-built. Your config files are adjusted to match. | Principle 2 still applies everywhere else. This change is needed on Intel, not a preference. |
| C3 🟡 | Editors: settings, keybindings, snippets and extensions for VS Code, Cursor, Windsurf and Zed, whichever capture finds. | Editors are where you notice a difference first. |
| C4 🟡 | **AI tools are treated as first-class.** That covers Claude Code settings, `CLAUDE.md`, custom commands, agents, skills and MCP servers (plugins that connect AI tools to other services), plus the same for Cursor, Codex and Gemini. Keys are stripped out and refilled from Bitwarden. | This laptop is for building with AI, and that setup is the hardest part to recreate from memory. |
| C5 🟡 | **Code is re-cloned from GitHub, not copied.** Capture flags every repo with uncommitted or unpushed work, so you push it before the old Mac is wiped. | Clean checkouts, and nothing lost that only existed locally. |

## D. macOS settings

| ID | Decision | Why |
|---|---|---|
| D1 🟡 | A chosen list of about 110 known settings: Dock, Finder, keyboard, trackpad, screenshots, hot corners, appearance, menu-bar clock and Stage Manager. Not a copy of every preference file. | A full copy brings over broken and hardware-specific values. A chosen list is predictable. |
| D2 🟡 | The Dock is rebuilt in the same order, minus any apps you dropped. | It's the first thing you see. |
| D3 🟡 | Utility apps' own preferences are exported and re-imported: Rectangle, iTerm2, Terminal profiles, AltTab and so on. | Those small tweaks are what make the Mac feel like yours. |
| D4 🟡 | Anything macOS won't let a script change becomes a checklist step that opens the right System Settings pane: privacy permissions, Touch ID, notifications. | The tool says exactly what to do instead of failing quietly. |

## E. Logins, secrets and keys

| ID | Decision | Why |
|---|---|---|
| E1 ✅ | Bitwarden is where passwords and secrets live. | Your choice. Its command-line tool lets restore fetch secrets without you copying and pasting. |
| E2 🟡 | **Three sign-ins unlock everything,** all by hand in the first 10 minutes: Apple ID (for the App Store), GitHub (in the browser) and Bitwarden (master password). | Everything else depends on these three. Doing them first means no surprise prompts halfway through. |
| E3 🟡 | API keys and tokens found in your config files move into one Bitwarden note. Restore writes them to a locked file your shell reads. Capture lists them by name only, never by value, so none are forgotten. | Your config stays shareable and your keys stay secret. |
| E4 🔁 | A **new SSH key** is created on the new Mac instead of copying the old one, and added to GitHub with one command. The old Mac's key is removed from GitHub when you retire that account (I2). | A key that never leaves its machine is the safe default. |
| E5 🟡 | A guided login checklist in the order things depend on each other: browser sync before Google, Google before Slack, and so on. It opens each app, you sign in and press Enter, and progress is saved. | Logins can't be automated safely, but they can be put in order and made quick. |
| E6 🟡 | Licence keys for paid apps live in Bitwarden. The checklist reminds you which apps need one. | It's always the licence key you can't find. |

## F. Your files (Downloads, Documents and the rest)

You asked how to bring these over. They take a different route from settings.

| ID | Decision | Why |
|---|---|---|
| F1 🟡 | Files never go to GitHub. They move straight from Mac to Mac. | Size and privacy. GitHub is for configuration. |
| F2 🟡 | **A map of your data comes first.** Capture measures every folder in your home folder, lists files over 1 GB, groups Downloads by age, and spots what already lives in iCloud, Google Drive or Dropbox. Those sync again on their own, so they don't need copying. | You decide with real numbers, and we don't copy anything twice. |
| F3 🟡 | The copy uses `rsync` (a file-copying tool that can resume and verify) over Wi-Fi or a cable, and skips junk. We don't use Migration Assistant: it brings everything, including the clutter we're avoiding, and it clashes with the account that already exists on the new Mac. The fallback is an external SSD. | A curated copy you control, not a full clone. |
| F4 🟡 | Defaults per folder: Documents, Desktop and Pictures are copied into place. Downloads goes into `Downloads/From old Mac/` so the new Downloads folder starts clean. Music and Movies are your call once you see their sizes. | Nothing is lost and the new Mac stays tidy. |
| F5 🟡 | Always skipped: caches, `node_modules` and other installed code dependencies, Python virtual environments, build output, the Trash and `.DS_Store` files. | They rebuild themselves, and they're most of the bulk. |
| F6 🟡 | After copying, file counts and checksums (fingerprints of each file's contents) are compared, before anything on the old Mac is wiped. | Being able to show the copy matches is better than trusting that it worked. |

## G. Safety and privacy

| ID | Decision | Why |
|---|---|---|
| G1 🟡 | Capture is read-only. It writes only to its own folder. It never reads Keychain, browser data, Mail, Messages, Photos content or serial numbers. | You can run it on your main machine without worrying. |
| G2 🟡 | Every copied config file goes through a secret scrubber. It recognises GitHub, OpenAI, Anthropic, Slack, AWS, Google, npm and Hugging Face tokens, passwords inside URLs, and any value named like `*_TOKEN`, `*_API_KEY` or `password`. A file holding a private key is skipped entirely. A final pass then rescans the whole capture. | Two layers of protection. In testing, a password hidden in a git URL rewrite slipped past the first layer, so the second was added. It catches that kind of leak anywhere in the capture. |
| G3 🟡 | Capture refuses to push to any repo GitHub shows publicly. It also refuses to push if it can't check. | A guardrail that blocks the push, not just a warning. |
| G4 🟡 | Restore never deletes. Anything it would overwrite goes to `~/.basestation-backup/<time>/` first. | Every change can be undone. |
| G5 🔁 | No wipe, so no Time Machine backup is needed. The old Mac is the backup for now. The tool never deletes anything on either Mac. | Your answer to Q1. |

## H. What it's like to use

| ID | Decision | Why |
|---|---|---|
| H1 🟡 | One command on the new Mac, copied from the README. | The whole pitch. |
| H2 🟡 | Step one is macOS updates, since it's been off for six months. | Update restarts would otherwise interrupt setup halfway. |
| H3 🟡 | Every prompt comes first, then it runs unattended (principle 5). It tells you when it's safe to walk away. | You can trust it enough to make coffee. |
| H4 🟡 | Progress is shown step by step, with a clear message whenever it needs you. | You always know where it is. |
| H5 🟡 | It ends with a one-page report: done, skipped, needs you, time taken. | Shows it worked, and makes a good screenshot for an interview. |

---

## I. The old Mac (it stays, as your wife's machine) 🔁

| ID | Decision | Why |
|---|---|---|
| I1 🟡 | Capture reads **only your account**. Your wife's account is never opened; capture only lists which accounts exist. | Her machine, her privacy. |
| I2 🟡 | **Retire, don't wipe.** After about 30 days, once the doctor report is clean: log out of your account on the old Mac, sign out of cloud apps there, and remove its SSH key from GitHub. | A dormant account with live logins on a shared machine is a risk. Logging out also stops its background apps (Dropbox, Docker and so on) from slowing her machine. |
| I3 🟡 | Copy your files now anyway, rather than reaching back to the old Mac later. | It's her daily machine now. The new Mac shouldn't depend on it. |

## J. The new Mac is Intel 🔁

| ID | Decision | Why |
|---|---|---|
| J1 🟡 | **Prebuilt first.** Command-line tools and language runtimes come through `mise`, which downloads ready-built binaries. | In September 2026, Homebrew moved Intel to its lowest support tier ([Homebrew support tiers](https://docs.brew.sh/Support-Tiers)): no new ready-built Intel packages. New versions would compile from source, and some take hours. |
| J2 🟡 | Homebrew is still used for apps, which are the vendors' own downloads and unaffected. It's also used for any tool that still has a ready-built Intel package. **Anything that would compile is skipped and listed for you**, never started silently. | No surprise multi-hour builds. You decide whether a tool is worth the wait. |
| J3 🟡 | iPhone/iPad apps are left behind with the reason shown, because they only run on Apple Silicon. Apple-Silicon-only downloads are flagged, and restore tries Homebrew's Intel version. | You know in advance instead of hitting a broken app. |
| J4 🟡 | Config files are adjusted for Intel: `/opt/homebrew` becomes `/usr/local`, and nvm, pyenv and rbenv start-up lines are commented out (not deleted). | Your shell starts without errors on day one. |
| J5 🟡 | Local AI models (Ollama) aren't re-downloaded. | Without Apple Silicon they run on the CPU and are too slow to be useful. |
| J6 🟡 | **This Mac's support is running out.** macOS 26 is the last macOS for Intel, Apple's security updates are expected to run to about 2028, and Homebrew drops Intel completely in September 2027. That's why A5 matters: keep the profile current, and the next move is `curate --target apple-silicon` plus one command. | You'll probably do this again within two years. Make that move trivial. |

## Restore: the order of steps

| # | Step | Who | Time |
|---|---|---|---|
| 1 | Run one command. It checks macOS updates; if it installs them, the Mac restarts and you run the command again. | You | 5 min |
| 2 | Apple's developer tools, Homebrew, mise | Auto | 5–10 min |
| 3 | Sign in to GitHub (browser), set a passphrase for the new SSH key, unlock Bitwarden (secrets loaded) | You | 5 min |
| 4 | A few questions (which folders, connect to the old Mac), then click Get on each App Store app | You | 5 min |
| | **☕ "You can walk away now."** | | |
| 5 | Essential apps. **You can work from here.** | Auto | 10 min |
| 6 | Everything else, plus dev tools (prebuilt) | Auto | 30–60 min |
| 7 | Config files, editors and extensions, AI tools, macOS settings, Dock | Auto | 5 min |
| 8 | Clone your code; copy your files from the old Mac and verify them | Auto | depends on size |
| 9 | Guided checklist: apps to download yourself, default browser, sign-ins in order | You | 15 min |
| 10 | Report: done, skipped, needs you | Auto | 1 min |

## Not in v1

- Windows or Linux.
- Keeping two Macs in sync all the time.
- Work laptops managed by an employer's IT team.
- Data inside apps, such as Slack history or Notion pages. That comes back from the cloud when you sign in.
- Wiping the old Mac. That's always your manual step.

---

## Open questions

| ID | Question | Status |
|---|---|---|
| Q1 | What happens to the old Mac? | ✅ It stays as your wife's interview-prep machine; your account goes stale. See section I. |
| Q2 | Is this your main machine for building with AI ("vibe coding")? | ✅ Assumed yes, so C4 and the essentials lean toward dev tools. Correct me if not. |
| Q3 | Whose accounts on the old Mac to bring? | ✅ Assumed to mean only your own account. Capture reads only that account (I1). |
| Q4 | "Integrate with prep on"? | ✅ Read as your wife's interview prep on the old Mac; no integration needed. |
| Q5 ❓ | Your **GitHub username**, and OK to call the public repo `basestation`? | Still needed before anything can be pushed. |
| Q6 ❓ | **Worth considering:** swap the roles? The Apple Silicon Mac is faster and supported for years longer. Interview prep (browser, video calls) runs fine on Intel. | Your call. The tool works either way: it's one flag, `--target`. |

---

## What testing caught

Each of these was found by testing on fake data and fixed before you ran anything:

- **A password leak.** A `.gitconfig` rule that rewrites GitHub URLs with a password leaked it into the plugin list. Fix: read raw URLs and strip credentials, plus a second scan of the whole capture. This is why there are two layers (G2).
- **Columns shifting.** Apps without an App Store ID had their columns shifted, because bash treats a tab separator as whitespace and merges empty fields. App paths ended up in the install list.
- **A missing secret.** A Perl regex quirk reset the captured name, so `ANTHROPIC_API_KEY` never made the secrets list.
- **A false "offline".** Restore refused to start because github.com returned an error page through a proxy. Any response now counts as online.
- **A doctor check that always passed** when the tool it checks wasn't installed.

## The story in 60 seconds (for interviews)

> I was moving to a new Mac and didn't want to lose a day or carry over six years of clutter. The interesting constraint was that my AI pair-programmer couldn't touch either laptop. So instead of a one-off script, we built a product: a read-only **capture** you can run anywhere, a **curation** step where I apply judgement (usage data showed which apps to leave behind), and a **restore** that's safe to rerun. Midway through, we found the new laptop was Intel, just after Homebrew stopped building packages for Intel. So "prebuilt first, and never start a compile without asking" became a rule. The biggest decisions were product decisions: a chosen list instead of a full clone, separating the public tool from the private profile, putting every human step at the start, and treating secrets as something that never touches git. In testing, a password slipped past the first layer of the secret scrubber, which is why there are now two.
