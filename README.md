# Payments Manager

macOS app that shows the USD/BRL exchange rate in the menu bar and tracks provider withdrawals. A Go engine checks Yahoo Finance, falls back to AwesomeAPI and keeps the last valid quote in a local cache. It runs on macOS 12 or later, built for Apple Silicon.

## Features

- See the rate and daily change in the menu bar, for example `US$ 5.73 ▼ 1.62%`. Open the menu for the day high, day low, source, and timestamps.
- Keep the last valid quote visible with a stale warning when both sources fail.
- Set a target such as `5.80` and get a macOS notification once the rate reaches it.
- Show a provider rate, such as the Higlobe VET, with the estimated BRL left to withdraw this month. See [Supported providers](docs/guide/pages/providers/index.md).
- **Payments Manager…** opens the window to record withdrawals, edit recurring payments, simulate amounts and see history. Data stays on this Mac.
- Change the refresh interval, switch between English and Brazilian Portuguese, or start the app at login from **Settings**.
- Closing the window keeps the menu bar item running. **Quit** removes it.

## Tech stack

- A native AppKit and SwiftUI app draws the menu bar item, the dialogs and the window.
- Go and its standard library. The engine lives inside the app bundle and does the quotes, alerts, payments and updates.
- [mise](https://mise.jdx.dev/) tasks for checks, tests and installation.

## Getting started

Download the installer from the [latest release](https://github.com/fascari/payments-manager/releases/latest), read it, then run it.

```bash
curl -fsSLO https://github.com/fascari/payments-manager/releases/latest/download/install.sh
bash install.sh
```

Add `--login-item` to open the app at login. Run `bash install.sh --uninstall` to remove the app and its data.

Version 3 no longer uses SwiftBar. Updating from version 2 removes the SwiftBar plugin and leaves SwiftBar itself installed. Your payments, withdrawals, history, alerts and settings are kept, and the app opens at login if the plugin did.

From a clone with mise installed, run `mise trust` after reviewing `mise.toml`, then `mise run install` to build and install the app.

## Documentation and contributing

- [Setup, configuration and removal](docs/guide/pages/dev-env/index.md)
- [How the app works and how the sources behave](docs/guide/pages/how-it-works/index.md)
- [Supported providers](docs/guide/pages/providers/index.md)
- [Report a bug or contribute a change](CONTRIBUTING.md)

## License

This project is licensed under the [MIT License](LICENSE).
