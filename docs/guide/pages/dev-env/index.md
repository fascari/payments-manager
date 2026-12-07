# Setup, configuration and removal

## Requirements

- macOS 12 or later. The release is built for Apple Silicon.
- [mise](https://mise.jdx.dev/), only to work from a clone.

## Install

Download `install.sh` from the latest release, read it, then run it.

```bash
curl -fsSLO https://github.com/fascari/payments-manager/releases/latest/download/install.sh
bash install.sh
```

The installer checks the download and the app's signature before it changes anything, asks a running Payments Manager to quit, and stops at the first failure. The app is not notarized, and the installer leaves macOS security settings alone.

| Option | Effect |
|---|---|
| `--login-item` | Open the app at login. |
| `--no-launch` | Do not open the app when the install ends. |
| `--uninstall` | Remove the app and everything it saved. |

Running the installer again updates the app in place.

## Update from version 2

Version 2 ran as a SwiftBar plugin. Open **About**, choose **Check for updates…** and accept the update, or run the installer from the latest release.

- The SwiftBar plugin is removed and SwiftBar itself is left alone.
- Your refresh interval is kept, and the app opens at login, as the plugin did.
- Payments, withdrawals, history, alerts, language and display settings keep their contents.
- A failed update puts everything back.

Going back to version 2.6.3 is not automatic, and the refresh interval resets to 1 minute.

## Using the app

- Closing the window keeps the menu bar item. Click the Dock icon to reopen the window, or choose **Quit** to remove the item.
- **Settings** holds the language, the refresh interval, what the bar shows, the total visibility and **Launch at login**.
- **Alerts**, **Add alert**: type a target such as `5,80`, `5.80` or `R$ 5,80`. A target above the current rate fires when the rate rises to it, and one below fires when it drops. Each alert fires once and goes away. Click an alert to remove it earlier.
- Alert notifications appear under Script Editor in System Settings, Notifications. If none show up, allow them there.
- Intervals under 1 minute add load on the sources without much gain.

## Work from a clone

```bash
mise trust
mise run test
mise run install
```

`mise run install` builds the app and passes extra flags to the installer, for example `mise run install -- --login-item`. `mise run lint` checks the code. Menu text lives in the two language catalogs under `internal/locale`, and both must keep the same keys.

## Release

```bash
mise run release v3.0.0
```

The task builds, checks and tests everything, then tags and publishes. Run it with `DRY_RUN=1` in a throwaway copy of the repository to run every check without publishing.

## Uninstall

```bash
bash install.sh --uninstall
```

This removes the app, its login item and everything it saved, including payments, withdrawals and history. SwiftBar is never touched.
