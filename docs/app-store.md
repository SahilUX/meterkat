# App Store listing: Meterkat for iPhone and Apple Watch

Everything to paste into App Store Connect for the next version. The copy describes what the app does today. When a feature changes, change it here too.

Character counts include spaces and are measured against Apple's limits.

## App information

| Field | Value |
|---|---|
| Name | Meterkat |
| Subtitle (26/30) | AI plan limits at a glance |
| Primary category | Developer Tools |
| Secondary category | Productivity |
| Support URL | https://sahilsaleem.com/apps/meterkat |
| Marketing URL | https://sahilsaleem.com/apps/meterkat |
| Privacy policy URL | https://sahilsaleem.com/apps/meterkat/privacy |
| Bundle ID | `com.sahil.meterkat` (the Apple Watch app is inside it: `com.sahil.meterkat.watchkitapp`) |
| Requires | iOS 17 or later. Apple Watch app: watchOS 10 or later |
| Sign-in required for review | No |

## Version 2.11.0 text

### Promotional text (170/170)

This can be changed at any time without a new review.

```text
See how much of your AI coding plans you have left and when each limit resets, on iPhone and Apple Watch. Needs the free Meterkat companion on your Mac or Linux computer.
```

### Keywords (98/100)

Comma-separated, no spaces after the commas. No provider or product names: Apple rejects other companies' trademarks in keywords. The description names the providers because that is what the app reads.

```text
AI usage,rate limit,quota,tokens,coding,developer,limits,tracker,monitor,widget,LLM,CLI,reset,pace
```

### Description (2496/4000)

```text
Know how much of your AI coding plans you have left, and when each limit resets, without opening a terminal.

Meterkat shows your session, daily, weekly and monthly limits for the AI tools you code with, on your iPhone and your Apple Watch.

WHAT YOU SEE
- A graph for every limit, counted as used or as left.
- An even pace line, so you can tell whether you are using a plan too fast.
- A forecast of when a limit will run out, and a banner for the one that runs out first.
- Estimated API cost and token counts for Claude Code and ChatGPT Codex, from the logs on your own computer. These are estimates at standard API prices, not a bill.
- Widgets for the Home Screen and Lock Screen.
- Handoff: carry on with the same limit in the Mac app.
- Alerts when a limit gets close to the level you choose, and when a limit resets.
- An Apple Watch app, plus complications for your watch face and Smart Stack.

PROVIDERS
Claude Code, ChatGPT (Codex), GitHub Copilot, Gemini CLI, Cursor, OpenCode Go, Kimi Code, MiniMax, Alibaba Model Studio, OpenRouter, Z.ai, DeepSeek, Token Harbor and Antigravity. Add the ones you use and sort them your way. A few are marked "Untested" in the app because their numbers haven't been checked against a live account yet.

HOW IT WORKS
Meterkat needs a small companion program on a Mac or Linux computer where your AI tools are signed in. It is free and open source. The companion reads the sign-ins your tools already store, asks each provider for your usage, and sends a summary to the app over your home network or Tailscale. Pair by scanning a QR code or pasting a link. You can pair more than one computer.

On a Mac, use the free Meterkat Mac app, which sets the companion up for you. Get it, and the Linux steps, at sahilsaleem.com/apps/meterkat.

Want to look around first? Tap "Try with sample data". It shows made-up usage, and you don't need a computer or a sign-in.

PRIVATE BY DESIGN
- No account, no sign-up, no ads.
- No analytics, no tracking, no crash reporting. The developer collects nothing.
- The companion on your computer sends each sign-in only to the provider it belongs to. The iPhone app never receives them.
- With owner access, you can see the named devices on a computer and revoke any of them, with Face ID to confirm.

Meterkat is open source (AGPL-3.0). Source code and issues: github.com/SahilUX/meterkat

Meterkat is not affiliated with, endorsed by or sponsored by any of the providers it shows. Product names belong to their owners.
```

### What's New in this version

```text
Your providers, your order, and a closer link with your Mac.

- Settings lists only the providers you added. Tap the plus to add more, and sort them by your own order, name, usage left or next reset.
- Slide along the provider bar to switch, with light haptics there and on switches, sliders and pairing.
- Handoff: open the same provider or limit on your Mac, and the other way round. It needs the Meterkat Mac app 2.11.
- A new extra-large All Limits widget on iOS 27.
- Widgets say when their numbers are cached, and how old they are.
- Forecasts start again when a provider refills a limit early.
- Codex is now called ChatGPT, because its limits count ChatGPT use too.
- Pairing links ask before they are used, and the app tells you when this iPhone's pairing was removed.

Your paired computers and settings carry over.
```

## Age rating

Answer **None** to every question in the questionnaire. The rating comes out as **4+**.

| Question | Answer |
|---|---|
| Cartoon or fantasy violence, realistic violence, prolonged graphic or sadistic realistic violence | None |
| Profanity or crude humor | None |
| Horror or fear themes | None |
| Mature or suggestive themes, sexual content or nudity (graphic or not) | None |
| Alcohol, tobacco, or drug use or references | None |
| Medical or treatment information | None |
| Simulated gambling, real gambling, contests, loot boxes | None |
| Unrestricted web access | None (the app has no web browser) |
| User-generated content, messaging and chat | None |
| Advertising | None |
| Parental controls, age assurance | None |

Apple changes this questionnaire from time to time. If a question here is missing or new, the answer is still "None" unless the app has gained that feature.

## App Privacy

Answer: **Data Not Collected**. Tracking: **No**.

Why this is accurate:

- The apps send data only to the user's own companion, on the user's own computer. The developer runs no server and receives nothing, so there is nothing to declare under "collected".
- No analytics, advertising, crash-reporting or other third-party SDK is in the app.
- `App/PrivacyInfo.xcprivacy` says the same: no tracking, no tracking domains, no collected data types. It lists one required-reason API, `UserDefaults`.

The full policy is [`docs/privacy.md`](privacy.md).

## Export compliance

- The app uses encryption only through what iOS provides: standard HTTPS/TLS, the Keychain and Face ID. It has no proprietary or non-standard encryption.
- That is exempt, and `ITSAppUsesNonExemptEncryption` is already `false` in the app's `Info.plist`, so App Store Connect should not ask for a compliance document.
- If the questionnaire is shown anyway: "Does your app use encryption?" Yes. "Does it qualify for an exemption?" Yes, it uses only standard encryption built into the operating system.

## Review notes

Paste this into the "Notes" field. No demo account is needed.

```text
Meterkat shows how much of a person's AI coding plans (Claude, ChatGPT, GitHub Copilot and others) they have left. It reads the numbers from a small open-source "companion" program that the user runs on their own Mac or Linux computer, where their AI tools are signed in. The app talks only to that companion, over the user's local network or Tailscale. There are no accounts, no sign-in and no server run by the developer.

You don't need a computer or a login to review it. The app has built-in sample data:

1. On the first screen, tap "Try with sample data". The same button is on the "Pair with your computer" step, on the Usage tab when nothing is paired, and in Settings.
2. The Usage tab shows made-up usage for Claude, ChatGPT and Copilot: limits, graphs, a forecast, a banner for the next limit to run out, and "API costs and tokens". Tap a graph for its detail. Switch provider with the logos above the tab bar.
3. OpenRouter is deliberately shown as not set up, so you can see how the app reports a missing key. This is not a fault.
4. The line "Sample data. Pair a computer to see yours." stays at the top of the Usage tab. "Exit sample data" is below it and in Settings.
5. The Apple Watch app and its complications show the same sample data, labelled as sample. iPhone widgets never show the sample data.

If you enter an address that doesn't answer, the pairing step says "Timed out" and still offers "Try with sample data". After "Skip for now", the Usage tab says "Can't reach the companion" and offers it too.

New in this version:
- Settings > Providers lists only the added providers. Add one with the plus, and sort them with the arrows button.
- Slide along the provider logos to switch. Haptics on controls and graphs.
- An extra-large All Limits widget on iOS 27. Widgets need a paired computer.
- Handoff with the free Meterkat Mac app, version 2.11 or later. It passes which provider and limit are open, with a hashed account identifier. It needs a paired Mac and is off with the sample data.
- The iPhone sends new numbers to the Apple Watch complications (not sample data).
- A pairing link opened from outside the app asks "Add client?" before anything is paired.
No new permissions.

Permissions:
- Camera: only to scan the pairing QR code the companion shows.
- Local network: to reach the user's companion on their home network.
- Face ID: to confirm revoking a paired device. This needs a paired computer with owner access, so the sample data doesn't show it.
- Notifications: usage limit and reset alerts.
All are optional for the sample data.

Networking: the companion uses plain HTTP on private network or Tailscale addresses that the user enters, so the iPhone app and its widgets allow arbitrary loads in App Transport Security. They connect to nothing else. The Watch app makes no network calls.

Provider names and logos only identify the plan being shown. Meterkat is not affiliated with these companies. Settings > About says so too.

Source code and setup steps: https://github.com/SahilUX/meterkat
Privacy policy: https://sahilsaleem.com/apps/meterkat/privacy
```

## Screenshots

Upload at least the 6.9-inch iPhone set. Apple scales it for smaller iPhones. The app is portrait only. Apple allows up to 10 per size, and the first three are the ones people see in search results. The order below is the order to upload.

### Where the data comes from

Take every frame from the **Release** build. Usage and Watch screens use "Try with sample data" and keep its label, because the app can't hide it and the screenshots must be truthful. Widgets never show the sample, so the Home Screen frame is paired with a throwaway local companion that serves made-up numbers. Never use a real account.

### iPhone, 6.9-inch (1320 × 2868, portrait)

An iPhone 18 Pro Max simulator, light mode, status bar at 9:41 with full battery. Files are in `docs/screenshots/app-store/`, in upload order.

| # | File | Screen |
|---|---|---|
| 1 | `iphone-6.9-1-usage.png` | Usage tab, Claude: the banner for the next limit, and the first graphs. |
| 2 | `iphone-6.9-2-detail-sheet.png` | The Claude weekly limit, opened from the banner. |
| 3 | `iphone-6.9-3-api-costs.png` | "API costs and tokens" for ChatGPT. |
| 4 | `iphone-6.9-4-widgets.png` | Home Screen widgets: both small ones and the large one, paired with a computer. |

### Apple Watch (416 × 496)

A 46mm Series 11 simulator paired with the iPhone running the sample data. App Store Connect uses one size for every watch.

| # | File | Screen |
|---|---|---|
| W1 | `watch-1-usage-list.png` | The provider list. |
| W2 | `watch-2-claude-limits.png` | Claude's limits. |
| W3 | `watch-3-codex-limits.png` | ChatGPT's limits. |

The Watch files show the sample data. Retake the sets when the UI changes.

### Before you upload

- No private details in any frame: no real email addresses, machine names, tokens or pairing links.
- No third-party branding beyond the provider logos the app draws itself, and no mention of other platforms or prices in captions.
- Check each screenshot at full size for clipped text.

## Before you submit

- Pricing and availability are set in App Store Connect and are not in this file.
- The privacy policy URL above must open to Meterkat's policy on sahilsaleem.com. Keep it in step with `docs/privacy.md`.
- Upload the build with the Watch app embedded, then check the build's version and number match what you submit.
- Re-read the review notes against the build you submit. If the demo flow changes, change them.
