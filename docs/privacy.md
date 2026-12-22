# Meterkat privacy policy

Last updated: 23 December 2026

Meterkat shows how much of your AI coding plans you have left. This page says what it does with your data. The short version: the developer collects nothing.

## The short version

- Meterkat has no analytics, no telemetry, no tracking and no crash reporting.
- The developer does not collect, receive, store or sell any data about you or your use of the app.
- Your AI provider sign-ins stay on your own computer.
- The apps talk only to the Meterkat companion that you run on your own computer.
- There are no accounts, no ads and no third-party SDKs.

## How Meterkat works

Meterkat has two parts.

1. **The companion** is a small program you run on a Mac or Linux computer where your AI command-line tools are signed in.
2. **The apps** (iPhone, Apple Watch and others) show what the companion reports.

The companion reads the sign-ins that your AI tools already store on that computer. It then calls each provider's own usage endpoint from that computer and puts the results in one summary. The apps ask the companion for that summary. Nothing passes through a server run by the developer, because there isn't one.

## What the companion reads and stores

All of this stays on your computer.

- **Provider sign-ins.** The companion reads the sign-in tokens and keys your AI tools and you have already stored on that computer, so it can ask each provider for your usage. It sends them only to that provider. They never leave your computer, and the apps never receive them.
- **Token logs.** To estimate what your usage would cost at standard API prices, the companion counts tokens in the local logs of tools such as Claude Code and Codex. It uses the token counts and model names. It does not send or store what you wrote.
- **Settings.** The companion keeps its settings, the records of paired devices and an audit log of revoked devices in `~/.config/meterkat`.
- **Usage history.** It keeps a history of your usage percentages and times, for the charts, in `~/.local/state/meterkat`. It holds no provider tokens and no conversation text. Points older than 35 days are dropped.

To delete this data, stop the companion and delete those two folders.

## What the apps store

- **On your iPhone:** the address of each companion you paired, a token for each, the latest usage summary and its history (so widgets and the app can show something offline), and your settings. An owner token, if you added one, is kept in the iOS Keychain on that iPhone only.
- **On your Apple Watch:** the usage numbers the iPhone sends it, kept so the Watch app and its watch face complications can show them. Ending the sample data on the iPhone removes them.

Removing a client in the app deletes its token from the iPhone. Deleting the app removes what it stored, but iOS can keep a Keychain item after an app is deleted. To be sure an owner token is gone, remove the client in the app first, or revoke the device on the computer.

## Who the apps talk to

The iPhone and Apple Watch apps connect only to your own companion, over your local network or over Tailscale. They do not contact the developer, an analytics service, an ad network or any other server.

The companion, running on your computer, contacts the AI providers you use, to read your usage. If you run `meterkat update`, it also downloads the new version from GitHub.

Traffic between an app and a companion on your local network is plain HTTP. Anyone on that network who can capture traffic could read it. Tailscale encrypts traffic end to end. See the [companion guide](../companion/README.md#security) for details.

## Paired devices and tokens

The companion has one shared token, kept in its settings file on your computer. An ordinary pairing link or QR code gives the iPhone that token. To cut off every device that uses it, run `meterkat config rotate-token` on the computer.

An owner pairing gives the device tokens of its own. The companion stores only a hash of those, never the tokens themselves. You can see these devices and revoke any of them, and a revoked device stops working at once.

## iPhone permissions

The iPhone app asks for these permissions. Each is used for one thing.

| Permission | Why |
|---|---|
| Camera | Only to scan the pairing QR code your companion shows. Nothing is recorded or saved. |
| Local network | To reach the companion on your home network. |
| Face ID | To confirm you want to revoke a paired device. Meterkat never receives your biometric data. iOS handles it. |
| Notifications | To tell you when a usage limit is close or has reset. The alerts are made on your iPhone. |

You can turn any of them off in iOS Settings. Without the camera, you can paste a pairing link or type the address and token instead.

## Sample data

"Try with sample data" shows made-up numbers built into the app. The sample needs no network connection and leaves nothing on the device when you exit.

## Children

Meterkat is a tool for people who use AI coding plans. It is not aimed at children, and it collects no personal data from anyone.

## Open source

Meterkat is open source under the AGPL-3.0 licence. You can read exactly what it does at [github.com/SahilUX/meterkat](https://github.com/SahilUX/meterkat).

## Changes

If this policy changes, the new version will be published at this address with a new date at the top.

## Contact

Questions about privacy: support@sahilsaleem.com
