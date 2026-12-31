<p align="center">
  <img src="steel_trading_desk.png" width="520">
</p>

# Steel Trading Desk

Native multiplatform discipline desk for discretionary VXX / SPY options traders.

![License](https://img.shields.io/github/license/ghostintheprompt/balls_of_steel)
![Platform](https://img.shields.io/badge/platform-iOS%20|%20iPadOS%20|%20macOS-blue)

**Public release — 2026-10-11.** First built and verified live against real Schwab
market data, during actual trading hours, on 2026-09-08 — not just compiled and assumed
correct. Made public a month later, after a real security/accuracy pass (no committed
secrets, no account-balance screenshots, docs checked against what the code actually
does). This is a personal tool, not a product: running it requires your
own Schwab Developer Portal registration (app key/secret entered locally,
stored in Keychain), since Schwab doesn't allow a shared credential to ship
inside an app. That's a real limitation on distributing this as something
other than source code — and it's not really a gap worth closing. A
modifiable shell that does nothing more than what building your own already
proves doesn't add anything; the point was building a real alert system for
one specific setup, disciplined enough to stop second-guessing a trade in
the moment, not shipping a product.

Steel Trading Desk is a local-first, accuracy-first desk for a personal VXX/VIX/VWAP playbook. The whole app is one screen: a single command verb (NO TRADE / WAIT / CLEARED) on top of a five-condition setup check. Its value is attention management plus data honesty: let the app watch the setup while you multitask, then alert only when the feed is live, fresh, sourced, complete, and worth a human look. The intended workflow is phone alert plus Thinkorswim/Schwab chart templates side by side, then manual execution after a fast human check. No brokerage automation, no autopilot, no fantasy fills.

## Core Features

| Feature | Description |
| :--- | :--- |
| **Five-condition Order of Attack** | Volume → valid ET window → VXX/VIX ratio + divergence direction → VWAP / key level → exact rejection pattern + timeframe (`Shooting Star · 5m`, `Bearish Engulfing · 1m`, etc.). Every gate shows its live number and a `PASS` / `BLOCK` / `NO` badge; nothing is hidden. |
| **10s live Schwab chart & sub-panels** | Native Swift Charts (`1m` / `5m` / `15m` / `1H`) fed by verified live Schwab candles only, with `VWAP`, `SMA20`, `SMA50`, ThinkOrSwim-style pattern pills (`SS`, `DJ`, `BE`, `HG`, `HM`), real-time volume bars with `200%` line, a **`VXX / VIX` Ratio & Divergence** panel (`1.45 MIN` / `1.60 PREM` + `RATIO \| DIV` toggle), and a synchronized hover crosshair + OHLCV readout strip. |
| **Live `VXX \| SPY` Desk & Options Chain** | 1-click **`VXX \| SPY`** switcher in the ticker strip flips live Schwab quotes, candles, volume, patterns, Order of Attack, and the **`OPTIONS CHAIN`** drawer between `VXX` (5-gate fade puts) and `SPY` (volume + window + VIX regime + VWAP/level + bullish/bearish pattern calls & puts). Highlights the #1 `★ BUY` pick with rationale (`0.55 Δ`, spread, DTE, tier budget), `QUALIFIED ONLY` filter, `FIT` tags, and 1-click ThinkOrSwim limit ticket copy (`BUY +N ... LMT`). |
| **Second Read (Prompt Desk)** | 2-column boiler-room cockpit pre-filled with your live `VXX` & `SPY` reads, 5-gate statuses, divergence, pattern, and **4 live directional option candidates** (`VXX Put`, `VXX Call`, `SPY Put`, `SPY Call`) for a side-by-side best-trade comparison. Includes all ET window plays (clickable anytime), Post-Trade Review, Crisis Mode, and Tilt Reset, with 1-click `COPY PROMPT` and `COPY + CLAUDE / CHATGPT / GEMINI`. |
| **Accuracy-gated alerts & 24x5 regimes** | Alerts fail closed on stale, disconnected, or frozen data. Optional `24x5 Extended Watch` mode models the real EXTO / Cboe GTH venue split and refuses to suggest VXX puts off frozen overnight closing chains (`16:15–07:30 ET`). |
| **Trade Journal & Desk Capture** | Automatic trade logging + desk screenshot on entry (`SignalMonitor` → `TradeJournal`), plus a toolbar **camera button** (1-click PNG to `~/Pictures/Steel Trading Desk` + clipboard) and native H.264 **`REC`** window capture. |
| **Schwab dev access** | Narrow-audience by design: enter your own Schwab developer app key and app secret, stored locally in Keychain, with a 7-day OAuth countdown and `Test VXX Chain` check in `Settings → SCHWAB`. No shared secret ships with the app. |
| **Session-close takeover** | From 16:10 to the 16:15 ET extended close, the phone prioritizes close-management rules, open risk, and the alert-session countdown. |
| **Boiler-room visual system** | CRT amber on near-black, IBM Plex everything, hairline borders, sharp corners. |
| **Local-first privacy** | Zero telemetry. Zero analytics. All data stays on your hardware. |

## Known issues

Disclosed on purpose, not hidden — this is a real personal tool, traded with for real, not a finished product:

- **Crash bug, audited and likely fixed, not yet re-proven live:** a `SIGSEGV` in `MarketDataService.handleQuoteUpdate` hit once during a live session (2026-09-08) — a thread-safety issue from concurrent Schwab-polling loops mutating a shared dictionary. Code audit (2026-10-11) found every caller that touches `MarketDataService`'s state (`SchwabService`, `LiveTapeService`, `SignalScanner`, `ExitSignalService`, `SignalMonitor`) is `@MainActor`-isolated, and `SchwabService.subscribeToQuotes` explicitly hops via `MainActor.run` before delivering quotes. The race this crash needed shouldn't be reachable anymore. Not re-confirmed against a live multi-hour session, since a one-time race isn't reproducible on demand — if you hit it again, that's a real finding, open an issue.
- **Schwab quirks you'll likely hit yourself:** masked error responses, symbol drift (`$VIX` not `$VIX.X`), and date-range gotchas around incomplete trading days — see `docs/SCHWAB_API_READINESS.md` for the real debugging history. Building this out meant pushing through each one by hand; running your own fork means you may have to do the same.
- **Refresh-token rotation unconfirmed:** whether Schwab actually rotates the refresh token with a fresh 7-day window on each silent refresh, or hard-expires 7 days after original auth regardless, hasn't been confirmed — only observable by watching real usage over time.
- **The OAuth callback URL is hardcoded to my own domain and won't work for you as-is.** `AppConfig.swift`'s `appLinkCallbackURL` points at `https://mdrn.app/apps/steeltradingdesk/schwab/oauth/callback`, intercepted via Universal Links because `mdrn.app` hosts the Apple App Site Association file declaring this app as that path's handler. Schwab's Developer Portal only lets you register a callback domain you actually control, so your fork needs its own: change `appLinkCallbackURL` and the bundle identifier (`app.mdrn.steel`) to a domain and host you own, host your own AASA file there declaring this app's new bundle ID as the handler, and register *that* callback URL in your Schwab Developer Portal app. Until you do, Schwab OAuth won't complete for your build — everything else in the app runs fine without it, you just won't get live data.

## Installation

There's no App Store listing — this only runs built from source, on your
own machine, with your own Schwab developer credentials.

```bash
git clone https://github.com/ghostintheprompt/balls_of_steel.git
cd balls_of_steel
cp .env.example .env   # then fill in your Schwab app key/secret
```

### Launching (macOS)

```bash
./scripts/run_local.sh
```

This builds (via full Xcode or standalone Command Line Tools `swiftc`),
refreshes `/Applications/Steel Trading Desk.app` with a permanent ad-hoc
macOS signature (no 7-day provisioning expiry on Mac), kills any
already-running instance, and launches the built binary directly — **not**
`open Steel_Trading_Desk.app` and not Xcode's own `Cmd + R`. Neither of
those forwards this shell's `.env` variables to the launched process (a real
macOS quirk, not a bug here), so a Cmd+R launch starts the app with no
Schwab credentials seeded and live mode silently never connects.
`run_local.sh` is the only launch path that actually seeds
`SCHWAB_APP_KEY` / `SCHWAB_APP_SECRET` on first run. Pass `--install-only`
to refresh `/Applications/Steel Trading Desk.app` without launching.

Xcode itself is still where you'd open the project to browse or edit code
(`open Steel_Trading_Desk.xcodeproj`), and iOS/iPadOS builds do go through
Xcode's own Run button as normal — this launch-script requirement is
specific to getting live Schwab data working on macOS. See `docs/BUILD.md`
for full dev setup including IBM Plex font bundling.

## Usage

1. **Tape:** Pull VXX, VIX, volume, VWAP, key level, pattern, and window from your charting platform — or use verified live market data when available.
2. **Sequence:** Watch the setup check on the Desk. Don't act until every condition clears.
3. **Chart:** Use the native chart only when Schwab live candles are connected; otherwise the chart explicitly shows what is missing.
4. **Prompt:** Use the Second Read panel only when a structured outside read helps.
5. **Execute:** Take a quick look to reject nonsense, then place trades manually in Thinkorswim, Schwab, or your own broker. Steel never places orders.
6. **Manage:** Track active risk through the 16:15 ET extended close; the app takes over the phone screen during the final close-management window.

## Privacy

**Local-only. No telemetry. No analytics. No tracking.**

Steel Trading Desk does not collect, store, or transmit any of your personal information or trading data. All tape entries stay in local storage; user-supplied Schwab developer credentials and API keys live in the platform Keychain; outbound calls go directly from your device to the services *you explicitly configure*. See `docs/PRIVACY.md` for the full disclosure.

---

Built by Michael Subrizi — [github.com/ghostintheprompt](https://github.com/ghostintheprompt)
