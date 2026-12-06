# Review: what restore will do

From capture `Alexs-MacBook-Pro-2026-12-06` of **Alex's MacBook Pro**, for a new **Intel Mac**. Curated 6 Dec 2026.

Change anything by adding a line to `overrides.txt` (for example `keep: Figma`) and running curate again.

| | |
|---|---|
| Essentials, installed first | 4 |
| Other apps via Homebrew | 2 |
| App Store apps (you click Get) | 1 |
| Apps to download yourself | 1 |
| **Left behind** | **3** |
| Dev tools via mise (prebuilt) | 7 |
| Tools via Homebrew formulae | 1 |
| Config files | 4 |
| Secrets to keep in Bitwarden | 6 |

## Essentials (installed first, about 10 minutes)

- Bitwarden (`bitwarden`)
- Google Chrome (`google-chrome`)
- Cursor (`cursor`)
- Slack (`slack`)

## Other apps

ChatGPT, font-jetbrains-mono-nerd-font

**App Store** (restore opens each page; you click Get): Things 3

**Download yourself** (no Homebrew cask known yet; Claude can look for one during curation):

- SomeVendorTool (`com.vendor.tool`)

## Left behind

- Headspace: iPhone/iPad app; these only run on Apple Silicon (use the web version)
- OldThing: never opened
- Zoom: not opened since 2023-02-01

## Might not run on Intel

- ChatGPT: the copy on the old Mac only runs on Apple Silicon; restore checks for an Intel version

## Dev tools

Through **mise**, from prebuilt binaries:

```toml
node = "20"
python = "3.12"
rust = "stable"
pnpm = "latest"
gh = "latest"
jq = "latest"
terraform = "latest"
```

Through Homebrew: tmux.
On Intel, any of these without a prebuilt download would compile from source. Restore checks first and skips those, listing them for you, instead of starting an hours-long build.

Global npm packages: @anthropic-ai/claude-code, typescript.

## Secrets

These names were found in your config files. Their values were never captured. During restore, after you unlock Bitwarden, you're asked for each value once. They're saved in a Bitwarden note called `basestation-env` and in `~/.config/basestation/secrets.env` (readable only by you), which your shell loads.

- `ANTHROPIC_API_KEY`
- `GITHUB_TOKEN`
- `NOTION_TOKEN`
- `OPENAI_API_KEY`
- `REGION`
- `SOME_SECRET`

## Needs your eyes

These lines held a secret that can't be filled in automatically (for example a password inside a URL). Fix them in the profile, or restore will list them as "needs you".

- `dotfiles/.gitconfig:4: [url "https://__REDACTED__@github.com/"]`
- `dotfiles/.npmrc:1: //registry.npmjs.org/:_authToken=__REDACTED__`
- `editors/vscode/settings.json:5: "openai.apiKey": "__REDACTED__",`
- `ai/claude-code/mcp-servers.json:6: "postgres://__REDACTED__@db.local/app"`
- `ai/cursor/mcp.json:5: "Authorization" : "__REDACTED__"`

## Your files

| What happens | Folder | Size |
|---|---|---|
| Copied into place | `Pictures` | 47.7 GB, including the Photos library (decided separately below) |
| Copied into a "From old Mac" subfolder | `Downloads` | 8.6 GB |
| Copied into place | `Documents` | 1.9 GB |
| Re-cloned from GitHub | `code` | 781 MB |
| You decide at restore | `Movies` | 390 MB |
| Copied into place | `Desktop` | 100 KB |
| Copied into place | `Library/Fonts` | 1 fonts |
| You decide at restore | `Pictures/Photos Library.photoslibrary` | 48.2 GB (say no if you use iCloud Photos) |

3 git repos are re-cloned into the same folders. 2 have work that isn't on GitHub; push it from the old Mac first (see the capture's SUMMARY.md).

## Because the new Mac is Intel

- Command-line tools and runtimes come through **mise**, which downloads prebuilt binaries. Homebrew stopped building Intel packages for new versions in September 2026, so the same tools through Homebrew would often compile from source.
- Config files are adjusted: `/opt/homebrew` paths become `/usr/local`, and nvm/pyenv/rbenv start-up lines are commented out because mise replaces them.
- iPhone/iPad apps can't run on Intel, so they're left behind. Local AI models (Ollama) aren't re-downloaded; they run slowly without Apple Silicon.
- Homebrew drops Intel completely in September 2027, and macOS 26 is the last macOS for Intel. Keep this profile current, so moving to the next Mac is one command.

