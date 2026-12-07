# How the app works

A timer in the app refreshes the quote on the interval you choose, and again when the Mac wakes up. If the network is not back yet, it retries a few seconds later.

## Flow

```mermaid
flowchart TD
  SB["the timer fires"] --> P{"Yahoo paused after a recent failure?"}
  P -- "no" --> Y{"Yahoo Finance answers with a valid quote?"}
  P -- "yes" --> A
  Y -- "yes" --> W["save the quote unless the saved one is newer"]
  Y -- "no" --> PAUSE["pause Yahoo for 5 min and keep the reason"] --> A
  A{"AwesomeAPI answers with a valid quote?"} -- "yes" --> W
  A -- "no" --> C{"saved quote?"}
  W --> R["menu with the quote"]
  C -- "yes" --> RW["menu with the saved quote and a stale warning"]
  C -- "no" --> E["menu bar shows US$ --.-- and the reason"]
```

## Sources

| Source | Freshness | Role |
|---|---|---|
| Yahoo Finance | seconds behind | primary |
| AwesomeAPI | a new quote every ~5 minutes | fallback |

Yahoo has no published rate limit and reserves its data for personal use, so it is paused for 5 minutes after any failure and AwesomeAPI takes over. Other sources were compared on 2026-11-26 and rejected because they update daily, lag by up to 20 minutes, or lack the day high and low. Both sources measure the daily change against the previous close. The menu shows only values a source returned.

A response is used only if it is a valid USD/BRL quote with a positive rate. A quote older than the saved one is ignored, so the rate never jumps back in time after a fallback.

## Stale states

- Every source fails. The menu bar text gets a `⚠` and the menu shows the reason and the last successful check.
- The source has not updated for more than 15 minutes. The menu shows a warning, since a closed market looks the same.
- Every source fails and nothing is saved. The menu bar shows `US$ --.-- ⚠`.
- Yahoo fails and AwesomeAPI answers. The menu says which source failed and why.

## Alerts

The direction of an alert comes from the rate when you add it. Alerts are checked each time a source answers, and never after every source failed, so a stale rate never fires one. A fired alert sends one notification and is removed. Rates are compared at the two decimals the bar shows, so 5.7351 shows as 5.74 and fires a 5.74 alert.

## Privacy

Requests carry no cookies, credentials or computer identifiers beyond the IP address any connection exposes.

## Providers

A provider is a payment service the app can show a rate for. See [Supported providers](../providers/index.md).
