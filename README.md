# Pod Battery

A macOS app that passively monitors AirPods battery health over time. Runs in the menu bar and silently records battery levels whenever your AirPods are connected, building up a picture of how drain rate and charge performance change across firmware updates and months of use.

## What it does

AirPods batteries wear out, but macOS only shows you a single percentage right now. Pod Battery quietly logs the left pod, right pod, and case every 30 seconds whenever your AirPods are connected, then turns that history into drain rates, charge times, and firmware comparisons. Use it to see how a pair is aging, compare multiple pairs side by side, or check whether a firmware update changed battery life.

| Live | History | Stats |
|------|---------|-------|
| ![Live battery levels for each pod and the case, with a real-time chart](docs/screenshots/live.png) | ![Chronological list of passive sessions and charge cycles](docs/screenshots/history.png) | ![Charge performance, passive drain rate, and drain trend over time](docs/screenshots/stats.png) |

| Drain test | Menu bar |
|------------|----------|
| ![Drain test setup with volume and pre-test checklist](docs/screenshots/drain.png) | ![Menu bar popover showing current battery levels](docs/screenshots/menu.png) |

## Features

- **Passive monitoring** — records battery every 30 s automatically while connected; no setup needed
- **Health trend charts** — drain rate per session over time, with a personal-best reference line
- **Drain tests** — controlled runtime tests using a continuous tone to keep the audio session active
- **Charge cycle tracking** — measures charge time via one-pod-in-case (real-time) or inferred from reconnect delta
- **Firmware history** — tracks each firmware version with first-seen date
- **Export** — full JSON/CSV backup, or anonymised community stats (no personal identifiers)
- **Menu bar** — lives in the menu bar; closing the window doesn't stop monitoring

## Requirements

- macOS 14 (Sonoma) or later
- AirPods paired via Bluetooth

## Installing

Download the latest `PodBattery-v*.zip` from the [Releases](https://github.com/mm0/pod-battery/releases) page, unzip it, and drag **PodBattery.app** into `/Applications`.

### First launch

macOS asks for two approvals the first time you open the app.

1. **Gatekeeper.** Because the app is self-signed rather than notarized by Apple, macOS blocks it. Click **Done** (not "Move to Trash"), then open **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to the "PodBattery.app was blocked" message. Authenticate, then click **Open**.

   ![Privacy & Security settings showing the Open Anyway button for PodBattery.app](docs/screenshots/open-anyway.png)

   You only need to do this once per downloaded version. Prefer the terminal? `xattr -dr com.apple.quarantine /Applications/PodBattery.app` does the same thing.

2. **Bluetooth.** Click **Allow**, or Pod Battery can't see your AirPods.

   ![Bluetooth permission prompt for PodBattery.app](docs/screenshots/bluetooth-permission.png)

   If you clicked Don't Allow by mistake, turn it back on under **System Settings → Privacy & Security → Bluetooth**.

### Advanced: Homebrew

If you manage apps with Homebrew, you can install from a cask instead of downloading the zip:

```bash
brew install --cask mm0/tap/pod-battery
```

The first-launch approvals above still apply. Update with `brew upgrade --cask pod-battery`. `brew uninstall --cask pod-battery` removes the app but keeps your battery history (stored in `~/Library/Application Support/Pod Battery`). If you already installed the app by hand, quit it and add `--force` to replace it with the Homebrew-managed copy.

## Building from source

```bash
git clone https://github.com/mm0/pod-battery
cd pod-battery
xcodebuild -project PodBattery.xcodeproj -scheme PodBattery -configuration Debug build
```

Or open `PodBattery.xcodeproj` in Xcode and press ▶.

## Releasing

### One-time signing setup

Create a self-signed code-signing certificate so the app doesn't re-prompt for Bluetooth permission on every build:

1. Open **Keychain Access**
2. Menu → **Certificate Assistant → Create a Certificate…**
3. Name: `Pod Battery Developer`
4. Identity type: **Self Signed Root**
5. Certificate type: **Code Signing**
6. Click **Create**

### Local release

```bash
./release.sh            # build, sign, and zip
./release.sh --publish  # also create a GitHub release (requires gh CLI)
```

Output: `PodBattery-v1.0.zip`

### GitHub Actions (automated)

Releases are built automatically when you push a version tag. Required one-time setup:

**Export your certificate:**
```bash
# In Keychain Access: right-click "Pod Battery Developer" → Export → save as cert.p12
base64 -i cert.p12 | pbcopy   # copies base64-encoded cert to clipboard
```

**Add secrets** in repo Settings → Secrets and Variables → Actions:

| Secret | Value |
|--------|-------|
| `SIGNING_CERT_P12` | paste the base64 output from above |
| `SIGNING_CERT_PASSWORD` | the password you set when exporting |

**Trigger a release:**
```bash
git tag v1.0 && git push origin v1.0
```

The action builds on macOS 15, signs, zips, and attaches the artifact to a GitHub release with auto-generated notes.

### User installation note

Because the certificate is self-signed (not a Developer ID), macOS shows a Gatekeeper warning on first launch. Users approve it once via **System Settings → Privacy & Security → Open Anyway**; see [Installing](#installing). The right-click → Open shortcut no longer works on macOS 15 and later.

## License

Business Source License 1.1 — free for personal, non-commercial use. Commercial or corporate use requires a paid license from the copyright holder. Each release automatically converts to GPL-3.0-or-later four years after it's published. See [LICENSE](LICENSE) for the full terms.

## Disclaimer

Pod Battery is an independent, unofficial project. It is not affiliated with, endorsed by, or sponsored by Apple Inc. AirPods, AirPods Pro, AirPods Max, and the AirPods logo are trademarks of Apple Inc.; they're referenced here only to describe hardware compatibility.

Battery percentages and drain-rate figures are read from macOS system APIs and are estimates — they may not exactly match the numbers macOS or your AirPods report elsewhere, and shouldn't be relied on for warranty claims or safety-critical decisions.

This software is provided "as is," without warranty of any kind, to the extent permitted under the license terms in [LICENSE](LICENSE). The author is not liable for any damages or data loss arising from its use.
