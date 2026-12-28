<p align="center">
  <img src="custom_components/meterkat/brand/icon@2x.png" width="128" height="128" alt="Meterkat app icon">
</p>

<h1 align="center">Meterkat</h1>

<p align="center">
  How much of your AI coding plans you have left, and when each limit resets.<br>
  <a href="https://sahilsaleem.com/apps/meterkat">sahilsaleem.com/apps/meterkat</a> ·
  <a href="https://apps.apple.com/app/id6818635379">App Store</a> ·
  <a href="https://github.com/SahilUX/meterkat/releases">Downloads</a> ·
  <a href="companion/README.md">Companion guide</a>
</p>

Meterkat shows your session and weekly limits, a usage chart for the current window, where you are against an even pace, and API cost estimates. It runs on iPhone, Apple Watch, Mac, Android, Wear OS and Home Assistant.

**Providers:** Claude Code, Codex, GitHub Copilot, Gemini CLI, Cursor, OpenCode Go, Kimi Code, MiniMax, Alibaba Model Studio, OpenRouter, Z.ai, DeepSeek, Token Harbor and Antigravity.

> [!WARNING]
> Cursor, Z.ai, Kimi Code, Gemini CLI and Antigravity are untested: nobody testing Meterkat has an account with them, so their parsers are built from other open-source trackers and their numbers may be wrong. If one looks wrong, [open an issue](https://github.com/SahilUX/meterkat/issues) with what the provider's own page shows and the companion's log line for it, which lists the response's keys and never its values. Never paste tokens or keys. See [Untested providers](companion/README.md#untested-providers).

> [!NOTE]
> Something wrong or missing? Tell us in [Issues](https://github.com/SahilUX/meterkat/issues).

## How it works

A small **companion** runs on the Mac or Linux machine where your AI CLIs are signed in. It reads the sign-ins those CLIs already have, polls each provider's usage endpoint and serves one normalized snapshot. The apps read that snapshot over your LAN or Tailscale.

The companion sends each provider token only to the provider it belongs to. It never sends them to the apps, which only see usage numbers.

## Requirements

| Component | Needs |
|---|---|
| Companion | Python 3.9+. The macOS and Linux installer uses curl. [Experimental Windows foreground mode](#native-windows-experimental) is also available. |
| iPhone app | iOS 17+ |
| Apple Watch app and complications | watchOS 10+, paired with an iPhone running Meterkat. Complications in four sizes: circular, corner, rectangular and inline |
| Mac app | macOS 15 Sequoia+, Apple silicon or Intel |
| Android app | Android 8.0+ |
| Wear OS app | Wear OS 3+, paired with a phone running Meterkat. Adds a tile and complications (ring, short text, long text) for the most-used limit |
| Home Assistant | 2026.10+ |

## Downloads

| Platform | How to get it |
|---|---|
| Companion (macOS, Linux) | `curl -fsSL https://raw.githubusercontent.com/SahilUX/meterkat/main/install.sh \| sh` |
| Mac app | [`Meterkat.dmg`](https://github.com/SahilUX/meterkat/releases) (notarized; drag Meterkat to Applications), or Homebrew (below) |
| Android phone | [`Meterkat-android.apk`](https://github.com/SahilUX/meterkat/releases), or [add it to Obtainium](https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.sahil.meterkat%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2FSahilUX%2Fmeterkat%22%2C%22author%22%3A%22SahilUX%22%2C%22name%22%3A%22Meterkat%22%2C%22preferredApkIndex%22%3A0%2C%22additionalSettings%22%3A%22%7B%5C%22includePrereleases%5C%22%3A%20true%2C%20%5C%22fallbackToOlderReleases%5C%22%3A%20true%2C%20%5C%22apkFilterRegEx%5C%22%3A%20%5C%22%5EMeterkat-android%5C%5C%5C%5C.apk%24%5C%22%2C%20%5C%22invertAPKFilter%5C%22%3A%20false%2C%20%5C%22verifyLatestTag%5C%22%3A%20false%7D%22%7D), which installs new GitHub releases for you. The app also checks for updates itself (Settings > About) |
| Wear OS | [`Meterkat-wear.apk`](https://github.com/SahilUX/meterkat/releases), installed once from a phone or with `adb install` ([Wear OS](#wear-os), below). After that the watch app updates itself |
| iPhone and Apple Watch | [App Store](https://apps.apple.com/app/id6818635379). The Watch app comes with the iPhone app |
| Home Assistant | Home Assistant Marketplace (HACS before 2026.11): add `https://github.com/SahilUX/meterkat` with **Add from link** ([how](companion/README.md#home-assistant)) |

The Mac, Android and Wear OS files are on the [Releases](https://github.com/SahilUX/meterkat/releases) page: pick the newest one.

### Mac app with Homebrew

```sh
brew tap sahilux/tap
brew trust sahilux/tap
brew install --cask meterkat
```

Homebrew asks you to trust a third-party tap before it installs from it.

### Wear OS

The watch app needs the Android phone app on the paired phone. Install it once:

1. On the watch, turn on Developer options (tap Build number seven times, under Settings > System > About), then turn on Wireless debugging in Developer options. Keep the watch on the same Wi-Fi as the phone or computer.
2. Install `Meterkat-wear.apk`:
   - **From a phone, no computer:** download the APK on the phone, open an app that installs APKs on a watch over wireless debugging (for example Wear Installer 2 or Bugjaeger), pair it with the code the watch shows, and install the APK.
   - **From a computer:** `adb pair <watch address>`, `adb connect <watch address>`, then `adb install Meterkat-wear.apk`.
3. Let Meterkat install its own updates. Most watches have no setting for this, so run it over the same connection (Bugjaeger and `adb shell` both work):
   `appops set com.sahil.meterkat.wear REQUEST_INSTALL_PACKAGES allow`
4. Turn off Wireless debugging.

Later updates come from the watch app. When you open it, it checks GitHub at most every 12 hours and shows **Update to x.y.z** at the top; **Check for updates** is at the end of the list. If the watch won't install the update, the app says so: install the new APK the same way as the first time, over the old one.

## Get started

1. **Install the companion** on the computer where your AI CLIs are signed in:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/SahilUX/meterkat/main/install.sh | sh
   meterkat setup
   ```

   On a Mac you can skip this step: the Mac app installs the companion on first run.

2. **Pair a device.** Run `meterkat pair` and scan the QR code with the iPhone or Android app. The Mac app shows the same code in its Settings.

3. **Keep it current** with `meterkat update`.

<details>
<summary>More install options</summary>

- **Files only, no background service:**
  `curl -fsSL https://raw.githubusercontent.com/SahilUX/meterkat/main/install.sh | sh -s -- --files-only`
- **From a git checkout:** `./companion/install.sh`. Then `meterkat update` pulls that checkout. On Linux it runs interactive setup.
- **Mac app from source:** `Mac/build.sh --install`.

</details>

[`companion/README.md`](companion/README.md) has the full guide: providers, commands, the snapshot format, pairing, safe remote access and Home Assistant.

### Windows Subsystem for Linux (WSL 2)

Install inside Ubuntu with the Linux instructions above. For a background user
service, [enable systemd](https://learn.microsoft.com/windows/wsl/systemd), then
run `meterkat install`. Without systemd, install with `--files-only` and run
`meterkat serve` in an open WSL terminal. WSL can stop after its last session
ends. `wsl --shutdown` stops the companion until the distribution starts again.

Sign in to your provider CLIs inside Ubuntu. The companion uses the Linux home
directory and credential stores. For example, Windows Claude Code uses
`%USERPROFILE%\.claude\.credentials.json`, and Windows Codex can use
`%USERPROFILE%\.codex\auth.json` or the Windows credential store. WSL does
not look in those Windows locations automatically.

WSL's default NAT allows the Windows host to use localhost. A phone needs an
address it can reach, such as Tailscale running inside WSL or a LAN address
forwarded to WSL and set with `meterkat config set local-url URL`. For
[mirrored networking](https://learn.microsoft.com/windows/wsl/networking),
allow inbound traffic on the companion port through the applicable Windows and
Hyper-V firewalls. The hosted Windows Server runner could not enable mirrored
networking.

CI verified the install, foreground CLI, health endpoint, systemd service,
and fake-client pairing from Windows on WSL 2. The service was unreachable 30
seconds after the last WSL command exited and after `wsl --shutdown`. It
started again when Ubuntu restarted with the user service enabled. Real phone
pairing, Tailscale, and operation on a typical Windows PC remain untested.

### Native Windows (experimental)

From a checkout, run `py -3 companion/meterkat.py serve` in PowerShell. In
another window, use the same command with `usage`, `history`, `watch --once`,
`status`, `pair`, or `devices` in place of `serve`. The companion checks the
permissions on `%LOCALAPPDATA%\Meterkat` before opening its configuration.
For `pair --png`, use a new file in that private directory, such as
`"$env:LOCALAPPDATA\Meterkat\pairing.png"`.
Automatic startup and a Windows installer are outside this release. CI uses
fake provider data. Real sign-ins and phone pairing are untested.

| Provider | Windows sign-in location or method |
| --- | --- |
| Claude Code | `%USERPROFILE%\.claude\.credentials.json`, or `CLAUDE_CONFIG_DIR`. [Claude Code authentication](https://code.claude.com/docs/en/authentication) |
| Codex | `%USERPROFILE%\.codex\auth.json` in file mode, or `CODEX_HOME`. Meterkat reads file mode. [Codex authentication](https://developers.openai.com/codex/auth) |
| OpenCode | OpenCode 1 stores credentials in `auth.json` in its data directory (typically `%USERPROFILE%\.local\share\opencode`). OpenCode 2 uses SQLite. [OpenCode provider storage](https://opencode.ai/docs/cli/providers/) |
| GitHub Copilot | Meterkat uses `gh auth token`, a saved key, or the GitHub token environment variables. GitHub CLI normally keeps its configuration under `%APPDATA%\GitHub CLI`. [GitHub CLI environment](https://cli.github.com/manual/gh_help_environment) |
| Gemini CLI | The legacy OAuth file is `.gemini\oauth_creds.json` under the Windows home or `GEMINI_CLI_HOME`. Meterkat reads that file when available. [Gemini CLI source](https://github.com/google-gemini/gemini-cli/blob/main/packages/core/src/config/storage.ts) |
| OpenRouter, Z.ai, DeepSeek, Token Harbor | Use provider API keys through `config set-key`. |
| Kimi Code | `%USERPROFILE%\.kimi\credentials\kimi-code.json`, or the directory selected by `KIMI_SHARE_DIR`. [Kimi data locations](https://github.com/MoonshotAI/kimi-cli/blob/main/docs/en/configuration/data-locations.md) |
| MiniMax | `%USERPROFILE%\.mmx\config.json`, or `MMX_CONFIG_DIR`. [MiniMax CLI](https://github.com/MiniMax-AI/cli) |
| Antigravity | The CLI uses the OS keyring. Meterkat calls `agy` and does not open the keyring directly. [Antigravity authentication](https://antigravity.google/docs/install/?tab=cli) |
| Cursor, Alibaba Coding Plan | The Windows sign-in stores that Meterkat can use are unconfirmed. |

## What's in the repo

| Path | What it is |
|---|---|
| `companion/` | The companion: a Python CLI and HTTP server, standard library only |
| `Mac/`, `MacWidgets/` | Mac app with a menu bar item, a window, and desktop and Notification Center widgets |
| `App/`, `Watch/`, `Widgets/`, `WatchWidgets/` | iPhone app, Apple Watch app, iPhone widgets and Apple Watch complications |
| `Shared/` | Client code shared by the Apple apps |
| `Android/` | Android phone and Wear OS apps (Kotlin, Jetpack Compose) |
| `custom_components/meterkat/` | Home Assistant integration |

## Contributing

[`AGENTS.md`](AGENTS.md) has the build and test commands for each platform and the rules a change must follow. For example, the `/v1/*` wire format only changes additively, so installed apps keep working.

## License

Copyright (c) 2026 Sahil Saleem

Licensed under the [GNU Affero General Public License v3.0](LICENSE). You may reuse, change and sell it. Anything you distribute that includes it must stay AGPL-3.0 with source, and so must a modified version you run as a network service for others.

Meterkat is not affiliated with any of the providers it tracks.
