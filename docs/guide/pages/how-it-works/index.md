# How the plugin works

SwiftBar runs the wrapper `usdbrl.<interval>.sh`, which holds the menu metadata and forwards refreshes and menu actions to the Go binary in `~/Library/Application Support/usdbrl-swiftbar/bin/usdbrl`. The file name still controls the refresh interval.

## Flow

```mermaid
flowchart TD
  SB["SwiftBar runs the plugin every minute"] --> P{"Yahoo paused after a recent failure?"}
  P -- "no" --> Y{"Yahoo Finance answers with a valid quote?"}
  P -- "yes" --> A
  Y -- "yes" --> W["write the cache unless the cached quote is newer"]
  Y -- "no" --> PAUSE["pause Yahoo for 5 min and keep the reason"] --> A
  A{"AwesomeAPI answers with a valid quote?"} -- "yes" --> W
  A -- "no" --> C{"valid cache?"}
  W --> R["menu with the quote"]
  C -- "yes" --> RW["menu with the cached quote and a stale warning"]
  C -- "no" --> E["menu bar shows US$ --.-- and the reason"]
```

## Choosing the sources

The sources were compared on 2026-11-26 by querying each one directly.

| Source | Freshness | Key | Day high, low and change | Outcome |
|---|---|---|---|---|
| Yahoo Finance chart endpoint | 1 to 11 s behind | no | yes | primary |
| AwesomeAPI `/json/last` | new quote every ~5 min, CDN cache up to 5 min | no | yes | fallback |
| Google Sheets `GOOGLEFINANCE` | up to 20 min | Sheets only | no high or low for currencies | rejected |
| Banco Central PTAX | a few bulletins a day | no | no | rejected |
| Frankfurter and open.er-api | daily | no | no | rejected |
| Binance `USDTBRL` | real time | no | 24 h window | rejected, prices USDT instead of USD |

Yahoo's chart endpoint isn't documented, has no published rate limit and Yahoo's terms reserve the data for personal use. That's why AwesomeAPI stays as a documented fallback and why Yahoo is paused for 5 minutes after any failure instead of being retried every minute.

Yahoo answers `USDBRL=X` with either `USDBRL=X` or its alias `BRL=X` in the `symbol` field, so the plugin accepts both as long as `currency` is `BRL`.

AwesomeAPI is served through a CDN with `Cache-Control: max-age=300` and rejects random query strings with a `301` and an `x-api-warn-message` header, so the plugin never tries to bypass its cache.

## Fields and the daily change

| Value | Yahoo Finance | AwesomeAPI |
|---|---|---|
| Rate | `regularMarketPrice` | `bid` |
| Daily change | `regularMarketChangePercent` | `pctChange` |
| Day high | `regularMarketDayHigh` | `high` |
| Day low | `regularMarketDayLow` | `low` |
| Source time | `regularMarketTime` | `timestamp` |

Both sources measure the daily change against the previous close, not against the previous check. On 2026-11-26 Yahoo reported `previousClose` 5.821, and the AwesomeAPI `bid - varBid` matched the same 5.8210 close from its daily history endpoint. The menu shows only values the source returned, rounded to two decimals.

## Validation and cache

A response is accepted only when all of these hold.

- The JSON parses and the pair matches USD/BRL.
- Rate, high and low are decimal numbers and the rate is above zero.
- The daily change is a decimal number with an optional sign.
- The timestamp is a 9 to 11 digit integer.

The quote is stored as one tab-separated line in `~/Library/Caches/usdbrl-swiftbar/last.tsv`, with mode 700 on the directory and 600 on the file. Writes go through a temporary file and an atomic rename. Reads validate the line again. When a source returns a quote older than the cached one, the plugin keeps the newer quote, which avoids jumping back in time after a fallback.

## Stale states

- Every source fails. The menu bar text gets a `⚠` suffix and the menu shows the reason and the time of the last successful check.
- The source hasn't published a new quote for more than 15 minutes. The menu shows a warning and the menu bar text stays the same, because a closed market looks the same.
- Every source fails and there's no valid cache. The menu bar shows `US$ --.-- ⚠`.
- The home directory can't be found. The menu bar shows `US$ --.-- ⚠` and the reason, and the plugin reads and writes nothing. `--version` and runs that set both state directories still work.
- Yahoo fails and AwesomeAPI answers. The menu shows which source failed, why, and that AwesomeAPI is in use.

Invalid responses include the HTTP status in the reason. The plugin reports missing quotes through its menu and exits successfully, so SwiftBar can show the reason and keep the actions available.

## Alerts

Each alert is one `above <rate>` or `below <rate>` line in `~/Library/Application Support/usdbrl-swiftbar/alerts`, with mode 600. The direction comes from the cached rate when the alert is added. Alerts are checked whenever a source responds, against the rate shown, which is the cached one when the cache holds a newer quote. They are never checked after every source failed, so a stale rate never fires one. A fired alert sends one notification and is removed.

Alerts work at the precision the menu bar shows. New targets are stored with up to two decimals, and both values are rounded before comparison, so a rate of 5.7351 shows as 5.74 and fires a 5.74 alert. The plugin preserves the text of existing targets until they are removed.

The target typed in the dialog and the notification text reach AppleScript as `on run` arguments, never spliced into the script source, and the target must be a positive decimal number.

## Privacy

Requests carry the URL, an `Accept` header and the user agent `usdbrl-swiftbar/1.0`. No cookies, credentials or computer identifiers are sent beyond the IP address that any connection exposes.

## Higlobe withdrawals

Payment estimates, the current month, and local history live in `internal/payout`. The root package owns the calculations and the saved month. `provider` fetches rates, `desktop` serves the converter protocol and contains the SwiftUI sources, and `internal/menu` owns the provider submenu and the menu-bar summary. The plugin supplies the market quote and dispatches commands.

Higlobe state stays on this Mac.

- Recurring payments are `~/Library/Application Support/usdbrl-swiftbar/higlobe/payments.json`.
- The current month is `monthly-withdrawals.json` in that same directory.
- Closed months are `monthly-history.json` in that same directory.
- The rate cache is `~/Library/Caches/usdbrl-swiftbar/higlobe/rate.json`.

Choose **Show in menu bar**, then **Higlobe · USDC/BRL**, to show the effective rate. With saved payments, the bar also shows the estimated BRL still left to withdraw this month. A settled payment is left out of that estimate. When nothing is left, the bar shows ≈ R$ 0.00. **Hide total from menu bar**, or the eye next to **Update rate** in Payments Manager, masks the amounts in the window and the total in the menu bar. The rate stays visible in the menu bar. Switching back to **USD/BRL rate** does not delete payments or withdrawals.

Amounts are visible while their fields or the numeric keypad are being edited. Check the menu bar after changing visibility in the window, since SwiftBar handles the refresh separately.

**Higlobe**, then **Payments Manager**, opens the window in the plugin language. The installed file remains `USD-BRL Payments.app`.

**This month** lists each withdrawal and shows the BRL estimate for each full recurring payment at the current reference rate. The estimate is not the remaining balance after withdrawals. Before the first withdrawal of a payment, set the date that USD arrived in the Higlobe account. That date is kept with the month. A row has a date, a USD amount, and an optional BRL amount. A row without BRL is marked on the month. Data saved before rows existed stays as **Prior balance**, and the update does not invent a date. **Split withdrawal** separates a dated amount from that balance. The monthly limit blocks a new withdrawal above what is left, and a smaller edit or a removal still works. When the recorded USD reaches the recurring amount, that payment is finished for this cycle. The next month starts again after you set the Higlobe receipt date. **Clear month** copies the withdrawals and the receipt date into **History** and empties the current month. Recurring amounts stay. When the calendar month changes, the previous month is archived the same way.

**History** lists those closed months from the local history file, including the Higlobe receipt date for each payment. That file is not sent off this Mac.

**Settings** edits the recurring payments. Each payment has an optional name and a USD amount. The calculator icon opens an on-screen keypad. A valid change saves when you leave the row or press Return.

**Simulation** tries one-off amounts at the checked rate or at a rate you type.

While **Higlobe · USDC/BRL** is selected, SwiftBar updates the rate on the plugin interval. **Update rate** checks immediately. That request posts a fixed sample amount and the country, not the saved payments or withdrawals. Estimates are calculated on this Mac. SwiftBar's debug output can include the amount shown in the bar. The bar marks the rate stale after an hour or a failed update. The public calculator rate can differ from the rate an account offers at withdrawal.
