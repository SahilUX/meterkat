# Meterkat privacy policy

Last updated: 25 December 2026

Meterkat shows how much of your AI coding plans you have left. This page says what it does with your data. Meterkat is made and published by Sahil Saleem ("the developer").

## The short version

- Meterkat has no analytics, no tracking and no crash reporting of its own.
- The developer does not collect, receive, store or sell any data about you or your use of the app. The one exception is an email you choose to send.
- Your AI provider sign-ins are sent only to the provider they belong to. The developer never gets them.
- The apps get your usage only from the Meterkat companion that you run on your own computer.
- The Mac, Android and Wear OS apps also ask GitHub whether there is a new version.
- There are no accounts and no ads.

## How Meterkat works

Meterkat has two parts.

1. **The companion** is a small program you run on a Mac or Linux computer where your AI command-line tools are signed in.
2. **The apps** (iPhone, Apple Watch, Mac, Android and Wear OS) and the Home Assistant integration show what the companion reports.

The companion reads the sign-ins that your AI tools already store on that computer. It then calls each provider's own usage endpoint from that computer and puts the results in one summary. The apps ask the companion for that summary. Nothing passes through a server run by the developer, because there isn't one.

The summary holds your usage percentages, reset times, plan names, estimated costs and token totals. It also holds the email address or name of each AI account, when the provider reports one, and the name of your computer, so the apps can tell accounts and computers apart.

## What the companion reads and stores

All of this is stored on your computer.

- **Provider sign-ins.** The companion reads the sign-in tokens and keys your AI tools and you have already stored on that computer, so it can ask each provider for your usage. It sends them only to that provider. The companion never sends them to the apps. If you type an API key into the Mac app, it passes the key to the companion on that Mac, which saves it in its settings.
- **Token logs.** To estimate what your usage would cost at standard API prices, the companion counts tokens in the local logs of tools such as Claude Code and Codex. It uses the token counts and model names. It does not send or store what you wrote.
- **Settings.** The companion keeps its settings, the records of paired devices (name, role and when they were added and last used) and an audit log of pairings and revocations in `~/.config/meterkat`. The audit log can include a device's network address.
- **Usage history.** It keeps a history of your usage percentages and times, for the charts, in `~/.local/state/meterkat`. It holds no provider tokens and no conversation text. Points older than 35 days are dropped.
- **Daily token totals.** It keeps these in the same folder, by day and model, so it can show an all-time estimate. They have no time limit.
- **A log.** The companion logs what it does, any errors, and the requests it gets with the network address each came from. On a Mac the log is `~/Library/Logs/meterkat.log`. On Linux it goes to the system journal.

To delete this data, stop the companion, then delete those two folders and, on a Mac, the log file. On Linux, the journal removes old entries by its own settings.

## What the apps store

- **On your iPhone:** the address of each companion you paired, a token for each, the latest usage summary and its history (so widgets and the app can show something offline), and your settings. An owner token, if you added one, is kept in the iOS Keychain on that iPhone only. A backup of your iPhone can include all of this, but an owner token can't be moved to another iPhone.
- **On your Mac:** the Mac app stores its settings, the latest usage summary for its widgets, and the addresses of other computers you add. The tokens for those are in the macOS Keychain. For its widgets, the app also keeps a copy of this Mac's own companion token in storage that only Meterkat's app and widgets share.
- **On your Android phone:** the address of each companion you paired, a token for each, encrypted with a key held by Android's keystore, the latest usage summary and its history, and your settings. None of it is included in Android backups.
- **On your Wear OS watch:** the latest usage summary the phone sends it, which includes the email address or name of each AI account, and your update settings. If your watch makes backups, they can include it.
- **In Home Assistant:** the companion's address and a token, in Home Assistant's own configuration. Home Assistant also records the sensors' history, as it does for any sensor.
- **On your Apple Watch:** the usage numbers the iPhone sends it, kept so the Watch app and its watch face complications can show them. Ending the sample data on the iPhone removes them.

Removing a client in the app deletes its token from that device. On a Mac, remove the computers you added before you delete the app, because macOS keeps an app's settings and Keychain items. Deleting the iPhone app removes what it stored, but iOS can keep a Keychain item after an app is deleted. To be sure an owner token is gone, remove the client in the app first, or revoke the device on the computer.

## Who the apps talk to

The apps connect to your own companion, over your local network or over Tailscale. None of them contacts the developer, an analytics service or an ad network.

- **iPhone and Apple Watch:** the iPhone app contacts nothing but your companion. The Watch app gets its numbers from the iPhone.
- **Mac, Android and Wear OS:** they also ask GitHub whether there is a new version, and download it from there when you choose to update. As with any website, GitHub sees your IP address. [GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) covers what it does with it. You can turn off the automatic check in the Mac app and the Android phone app.

Two parts of the apps come from others:

- **Mac:** the open-source [Sparkle](https://sparkle-project.org) updater checks for and installs updates.
- **Android and Wear OS:** Google Play services scans the pairing QR code and carries the usage numbers between phone and watch. Google may collect technical information about how its scanner performs. [Google lists it here](https://developers.google.com/ml-kit/android-data-disclosure). Your usage numbers are not part of that. When the watch isn't connected to the phone over Bluetooth, Google can pass the usage summary between them through its own servers, [encrypted](https://developer.android.com/training/wearables/data/overview).

If Handoff is on, your iPhone and Mac can pass each other which provider and limit you have open, using Apple's Handoff. Only the provider's name, the limit's name and a one-way code for the account are sent. Usage numbers, addresses, tokens and pairing links are not.

"Send feedback" opens a draft in your own email app. The developer gets only what you choose to send, and your email address with it.

The companion, running on your computer, contacts the AI providers you use, to read your usage. If you run `meterkat update`, it also downloads the new version from GitHub.

The companion also announces itself on your local network, so Home Assistant can offer to set it up. The announcement holds your computer's name, the companion's version, an ID for it and its port. To turn it off, run `meterkat config announce off`.

Traffic between an app and a companion on your local network is plain HTTP. Anyone on that network who can capture traffic could read it. Tailscale encrypts traffic end to end. See the [companion guide](https://github.com/SahilUX/meterkat/blob/main/companion/README.md#security) for details.

## Paired devices and tokens

Each phone, computer or Home Assistant you pair with a link or code gets a token of its own. The companion stores only a hash of it, never the token itself. You can see the paired devices and revoke any of them, and a revoked device stops working at once.

The companion also has one shared token, kept in its settings file on your computer. The Mac app uses it for the companion on the same Mac. So can an iPhone paired with a version before 2.10, an Android phone paired with a version before 2.11, and anything you set up by typing that token in. To cut off every device that uses it, run `meterkat config rotate-token` on the computer.

## iPhone permissions

The iPhone app asks for these permissions. Each is used for one thing.

| Permission | Why |
|---|---|
| Camera | Only to scan the pairing QR code your companion shows. Nothing is recorded or saved. |
| Local network | To reach the companion on your home network. |
| Face ID | To confirm you want to revoke a paired device. Meterkat never receives your biometric data. iOS handles it. |
| Notifications | To tell you when a usage limit is close or has reset. The alerts are made on your iPhone. |

You can turn any of them off in iOS Settings. Without the camera, you can paste a pairing link or type the address and token instead.

## Android permissions

| Permission | Why |
|---|---|
| Network access | To reach your companion and check GitHub for updates. |
| Notifications | To tell you when a usage limit is close or has reset. The alerts are made on your phone. |
| Run at startup | To schedule those reset reminders again after a restart. |
| Install apps | To install an update you chose to download. |
| Background battery use | Optional. So Android doesn't delay alerts and widgets. Meterkat asks only when you tap "Allow background use". |
| Fingerprint, face or screen lock | To confirm you want to revoke a paired device. Meterkat never receives your biometric data. Android handles it. |

The Wear OS app has only network access and the permission to install its own updates.

The QR code is scanned by Google Play services, so Meterkat itself has no camera permission.

## Sample data

"Try with sample data" shows made-up numbers built into the app. The sample needs no network connection and leaves nothing on the device when you exit.

## Children

Meterkat is a tool for people who use AI coding plans. It is not aimed at children.

## Open source

Meterkat is open source under the AGPL-3.0 licence. You can read exactly what it does at [github.com/SahilUX/meterkat](https://github.com/SahilUX/meterkat).

## Changes

If this policy changes, the new version will be published at this address with a new date at the top.

## Contact

Questions about privacy: support@sahilsaleem.com
