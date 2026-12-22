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

## Version 2.10.0 text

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

### Description (2383/4000)

```text
Know how much of your AI coding plans you have left, and when each limit resets, without opening a terminal.

Meterkat shows your session, daily, weekly and monthly limits for the AI tools you code with, on your iPhone and your Apple Watch.

WHAT YOU SEE
- A graph for every limit, counted as used or as left.
- An even pace line, so you can tell whether you are using a plan too fast.
- A forecast of when a limit will run out, and a banner for the one that runs out first.
- Estimated API cost and token counts for Claude Code and Codex, from the logs on your own computer. These are estimates at standard API prices, not a bill.
- Widgets for the Home Screen and Lock Screen.
- Alerts when a limit gets close to the level you choose, and when a limit resets.
- An Apple Watch app, plus complications for your watch face and Smart Stack.

PROVIDERS
Claude Code, Codex, GitHub Copilot, Gemini CLI, Cursor, OpenCode Go, Kimi Code, MiniMax, Alibaba Model Studio, OpenRouter, Z.ai, DeepSeek, Token Harbor and Antigravity. Turn off the ones you don't use. A few are marked "Untested" in the app because their numbers haven't been checked against a live account yet.

HOW IT WORKS
Meterkat needs a small companion program on a Mac or Linux computer where your AI tools are signed in. It is free and open source. The companion reads the sign-ins your tools already store, asks each provider for your usage, and sends a summary to the app over your home network or Tailscale. Pair by scanning a QR code or pasting a link. You can pair more than one computer.

On a Mac, use the free Meterkat Mac app, which sets the companion up for you. Get it, and the Linux steps, at sahilsaleem.com/apps/meterkat.

Want to look around first? Tap "Try with sample data". It shows made-up usage, and you don't need a computer or a sign-in.

PRIVATE BY DESIGN
- No account, no sign-up, no ads.
- No analytics, no tracking, no crash reporting. The developer collects nothing.
- Your provider sign-ins never leave your computer. The app only receives usage numbers.
- Each paired device gets its own token. You can see your paired devices and revoke any of them, with Face ID to confirm.

Meterkat is open source (AGPL-3.0). Source code and issues: github.com/SahilUX/meterkat

Meterkat is not affiliated with, endorsed by or sponsored by any of the providers it shows. Product names belong to their owners.
```

### What's New in this version

```text
Meterkat has a new design on iPhone and Apple Watch.

- Every limit is now a graph with an even pace line and a forecast. Drag along a graph to read any point.
- New Home Screen and Lock Screen widgets.
- Complications for your watch face and Smart Stack.
- Two more providers: Token Harbor and Antigravity.
- The setup guide says where to get the companion for your Mac or Linux computer.
- You can try the sample data even if pairing didn't work.
- Fixed Watch crashes caused by bad usage data, and a Back button that iPad window buttons covered.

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
Meterkat shows how much of a person's AI coding plans (Claude, ChatGPT Codex, GitHub Copilot and others) they have left. It reads the numbers from a small open-source "companion" program that the user runs on their own Mac or Linux computer, where their AI tools are signed in. The app talks only to that companion, over the user's local network or Tailscale. There are no accounts, no sign-in and no server run by the developer.

You don't need a computer or a login to review it. The app has built-in sample data:

1. On the first screen, tap "Try with sample data". The same button is on the "Pair with your computer" step, on the Usage tab when nothing is paired, and in Settings.
2. The Usage tab shows made-up usage for Claude, ChatGPT Codex and GitHub Copilot: limits, graphs, a forecast, a banner for the next limit to run out, and "API costs and tokens". Tap a graph for its detail. Switch provider with the logos above the tab bar.
3. OpenRouter is deliberately shown as not set up, so you can see how the app reports a missing key. This is not a fault.
4. The line "Sample data. Pair a computer to see yours." stays at the top of the Usage tab. "Exit sample data" is below it and in Settings.
5. The Apple Watch app and its complications show the same sample data, labelled as sample. iPhone widgets keep their not-paired state.

If you enter an address that doesn't answer, the "Can't reach the companion" screen offers the same sample data.

What is new in this version: a redesigned iPhone and Watch app, new widgets, Watch complications, two more providers, and a setup guide that says where to get the companion.

Permissions:
- Camera: only to scan the pairing QR code the companion shows.
- Local network: to reach the user's companion on their home network.
- Face ID: to confirm revoking a paired device.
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

Two ways to get clean screens:

- **Demo mode (made-up data, no private details).** Tap "Try with sample data". The screens show the "Sample data" bar. That is honest, and App Review accepts it, but it is on every screen.
- **A real companion with real data.** No "Sample data" bar. Check that no email address or machine name that should stay private appears in the frame before you upload.

The Apple Watch shows the sample data, with a "Sample data" label, while the demo is on. A complication on a watch face shows it too, marked "Sample".

### iPhone, 6.9-inch (1320 × 2868, portrait)

Take them on an iPhone 18 Pro Max (or any 6.9-inch model) in the simulator or on a device. Keep the status bar clean. Light mode for all, so the set looks consistent; add dark-mode versions only if there is room.

| # | Screen | What to show | Suggested caption |
|---|---|---|---|
| 1 | Usage tab, Claude page | Session, weekly and Fable bars, the "next limit" banner on top, the provider bar at the bottom. Reference: `docs/screenshots/ios-demo/usage.png`. | Every limit, and when it runs out |
| 2 | Weekly limit detail (tap the weekly row or the banner) | The chart with the actual line, the projection and the blocked stretch. Reference: `docs/screenshots/ios-demo/weekly-detail.png`. | See where your usage is heading |
| 3 | Usage tab, Codex page, scrolled to the cost card | Session and weekly bars, then "At standard API rates" and the token stats. Reference: `docs/screenshots/ios-demo/codex.png`. | Tokens and estimated API cost |
| 4 | Usage tab in the Graph style (Settings > Display > Graph) | Charts instead of bars for the Claude windows. | Bars or graphs, used or remaining |
| 5 | Widgets | Home Screen or Lock Screen with Meterkat widgets. Needs real paired data (widgets stay in their not-paired state in the demo), or a Debug build started with `-MeterkatDebugScreen widgets`, which draws the layouts from built-in sample data. | Limits on your Home Screen |
| 6 | Settings > Providers > a provider | The alert settings: threshold and reset alerts for one provider. | Alerts before you hit a limit |

Captured screens from the simulator in demo mode (1320 × 2868, light) are in `docs/screenshots/app-store/`: `iphone-6.9-1-usage.png`, `-2-detail-sheet.png`, `-3-codex-cost.png`, `-4-settings.png` and `-5-onboarding-pair.png`. They keep the "Sample data" bar, because the app can't hide it and the screenshots must be truthful. The cost-card shot stands in for row 3 and the Settings shot for the Settings screen. Retake them when the UI changes.

Optional: the "Pair with your computer" step (`docs/screenshots/ios-demo/onboarding-pair.png`) if the set needs a screen that explains the setup. It is a good last screenshot.

### Apple Watch

Apple Watch screenshots are optional but recommended, because the Watch app ships inside the iPhone app. Use the largest size App Store Connect asks for (an Ultra-class watch) and check the exact pixel size on the upload page, because Apple changes it.

| # | Screen | What to show |
|---|---|---|
| W1 | Provider list | The list with each provider's first window as a percent and a bar. |
| W2 | Provider detail | One provider's windows with their bars and reset times. |

Captured screens from a Series 11 46mm simulator in demo mode (416 × 496, an accepted size) are in `docs/screenshots/app-store/`: `watch-1-usage-list.png` (W1), `watch-2-claude-limits.png` and `watch-3-codex-limits.png` (W2). The list and the Codex frame keep the orange "Sample data" label. Retake them when the Watch UI changes.

These frames were taken with `NavigationStack` around the Watch app's root view. Without it, the rows in the Watch source at `bb25a2a` do not open the provider detail on the watchOS 27.2 simulator, and the list renders dimmed. Check on a watch before relying on the detail frames.

### Before you upload

- No private details in any frame: no real email addresses, machine names, tokens or pairing links.
- No third-party branding beyond the provider logos the app draws itself, and no mention of other platforms or prices in captions.
- Check each screenshot at full size for clipped text.

## Before you submit

- Pricing and availability are set in App Store Connect and are not in this file.
- The privacy policy URL above must open to Meterkat's policy on sahilsaleem.com. Keep it in step with `docs/privacy.md`.
- Upload the build with the Watch app embedded, then check the build's version and number match what you submit.
- Re-read the review notes against the build you submit. If the demo flow changes, change them.
