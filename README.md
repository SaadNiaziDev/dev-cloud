# DevCloud

**Your dev setup, remembered.** DevCloud finds every runtime, package manager, editor and extension on your Mac, tracks what changes, and installs it all again on your next Mac.

<p align="center">
  <img src="assets/media/devcloud-preview.gif" alt="DevCloud tour: discover tools, inspect versions, track changes, back up inventory, and set up a new Mac" width="720">
</p>

<p align="center">
  <a href="https://github.com/SaadNiaziDev/dev-cloud/releases"><b>Download for macOS</b></a> ·
  <a href="assets/media/devcloud-preview.mp4">Watch the 27-second video</a> ·
  <a href="#move-to-a-new-mac">Move to a new Mac</a> ·
  <a href="CLOUD_BACKUP.md">Cloud backup</a>
</p>

Free · macOS 14 or later · Apple silicon and Intel · the demo uses sample data.

## Why

A new Mac takes a day of remembering: which Node versions, which Python, that one CLI you installed in March, forty editor extensions. DevCloud keeps that list for you, without running your tools or reading your code.

## What it does

| | |
|---|---|
| **Discover** | Homebrew formulae and apps, Node, Python, Rust, Go, Java, Xcode tools, VS Code and Cursor with their extensions, and version managers like nvm and pyenv. |
| **Understand** | See versions, where each tool came from, and when two installations fight over your `PATH`. |
| **Track** | Opt in to monitoring from the menu bar. DevCloud records every install, upgrade and removal, and lets you save and compare snapshots. |
| **Back up** | Keep an off-device copy of your tool list in your account, so it survives a lost or broken Mac. |
| **Settings files** | Choose which apps’ settings to keep: shells, git, VS Code, Cursor, Zed, Neovim, terminals and more, or add any text file. They’re encrypted on your Mac with a password only you know. |
| **Set up a new Mac** | Sign in on the new Mac, pick your backup, tick what you want, and DevCloud installs it with Homebrew. |

## Move to a new Mac

<p align="center">
  <img src="assets/media/setup-new-mac.gif" alt="DevCloud on a new Mac: sign in, pick a backup, install the missing tools with Homebrew" width="720">
</p>

1. **On your old Mac:** open DevCloud, sign in, and choose **Backup → Back Up Now**.
2. **On your new Mac:** install DevCloud and sign in with the same GitHub account. **Set Up Mac** opens with your latest backup and a **Ready check** that tells you exactly what this Mac still needs:
   - **Apple Command Line Tools:** click **Install…** (Apple's small installer, about 5 minutes). You don't need the full Xcode app.
   - **A package manager:** DevCloud asks DevCloud cloud what fits this Mac's chip and macOS version.
     - Apple silicon on macOS 15 or later uses [Homebrew](https://brew.sh).
     - Intel Macs, and Apple silicon on older macOS, use [MacPorts](https://www.macports.org/install.php). Homebrew's installer refuses Intel Macs ("only supported on Apple Silicon processors").
   - Then click **Check Again**.
3. Untick anything you don't want and choose **Install**.
   - **Homebrew** installs inside DevCloud.
   - **MacPorts** runs in a Terminal window, because it needs administrator rights; type your Mac password there. DevCloud never sees it and updates each item as it finishes.
   - DevCloud picks versions that run on your macOS (for example an older Node.js on an older Mac). Anything with no version for your Mac says so instead of failing quietly.
4. **Apps:** with Homebrew they install directly. With MacPorts, each app has a **Download…** button for the developer's site.
5. **Extensions:** VS Code and Cursor extensions install with each editor's own tool once the editor is installed.
6. Copy the **Finish in Terminal** commands for runtime versions, such as `nvm install 22.11.0`.

To bring your settings too, choose apps under **Backup → Settings files** and set a password on the old Mac. On the new Mac, **Set Up Mac → Unlock…** asks for that password and restores the files you pick; anything they replace is kept beside them.

Review the package names before installing. A package manager installs the available release of the selected package. **Save Setup File…** gives you a `Brewfile` for `brew bundle`.

**Sign-ins to check** lists tools that may need fresh authorization. The optional
**Cursor · GitHub MCP connection** settings entry transfers a supported OAuth
connection. Authorize it in Cursor after restoring. The transfer excludes the
source config’s headers, commands and environment variables.

### Plan a move between macOS and Windows

```sh
devcloud-agent scan --local --inspect-editor-settings --format json --output inventory.json
devcloud-agent plan-restore inventory.json windows
```

Run the second command on the destination to include its installed tools in the
plan. Use `macos` for a Mac destination. The local plan lists package commands,
VS Code extensions, and supported editor preferences to merge manually. On
Windows, approve one supported tool by running
`devcloud-agent install-windows-package inventory.json git`.

## Install

Download `DevCloud.dmg` from the [latest release](https://github.com/SaadNiaziDev/dev-cloud/releases), drag DevCloud to Applications, and sign in with GitHub. DevCloud needs an account; it doesn't scan or show anything until you sign in.

The preview is not notarized yet, so macOS blocks the first launch. Open DevCloud once, then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. (On macOS 15 and later, right-click → Open no longer skips this.) Check the download against the SHA-256 checksum in the release notes.

## Privacy

- Discovery reads file and folder metadata. It never runs your tools or reads source code, `.env` files or keys.
- Monitoring, workspace folders and automatic backup are off until you turn them on. Backups upload only when you choose Back Up Now or enable automatic backup.
- Inventory backups include tool names, versions, sources, and the Mac’s OS version and chip. Selected configuration travels in an encrypted settings vault. Workspace metadata stays local. Delete backups or your account from the app at any time. [Cloud backup](CLOUD_BACKUP.md).

## Not ready yet

DevCloud never backs up keys, tokens or password files, and installs nothing without your approval. Settings files are end-to-end encrypted with your password; the tool list itself is protected by the server but not end-to-end encrypted. Keep your own backups too.

## Build from source

```sh
cargo test --locked
./scripts/package-macos.sh   # dist/DevCloud.app and DevCloud.dmg (universal)
```

Needs Rust 1.95+ with the `aarch64-apple-darwin` and `x86_64-apple-darwin` targets, and Xcode Command Line Tools.
