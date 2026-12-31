# Steel Trading Desk

Native SwiftUI (macOS + iOS) personal trading-alert desk. Watches VXX/VIX
live via Schwab market data and tells Michael when his own five-condition
VXX fade setup is actually live — volume, time window, ratio, VWAP/level,
pattern. It never places orders, reads balances, or manages positions.
Manual execution stays on Thinkorswim/Schwab; this app's only job is
"should I even be looking right now."

## The main goal

Already heavily documented — read these before assuming something isn't
written down:
- `docs/SCHWAB_API_READINESS.md` — the full Schwab integration story,
  including the 2026-09-07 root-cause writeup (routing, masked errors, wrong
  VIX symbol) for the first real live connection since the ~2025 prototype.
- `docs/BUILD.md` — project setup and local launch instructions. (`docs/SETUP.md` removed 2026-10-11 - it was a near-exact duplicate of `docs/trading docs/thinkorswim_complete_setup_2026.md`, the canonical ThinkOrSwim indicator setup doc; App Store Connect boilerplate and duplicate `.md.pdf` exports removed 2026-11-29 since Steel runs strictly as a personal local-built desk.)
- `docs/WIDGET_SCOPE.md` — macOS widget, scoped, not started.
- The trading strategy itself lives in `StrategySpec.swift` /
  `StrategyAuditor.swift` — the audited canonical thresholds. Settings →
  AUDIT → Run checks code against them for real, deterministically. Last run
  by Michael: all pass.

## Public release (reversed 2026-10-11)

Made public on GitHub and shared on LinkedIn, deliberately and transparently: Michael trades with this for real, and is sharing it as-is for anyone who wants to fork/modify it for their own setup - not as a polished product.

The reasoning that kept this private through September still matters, just doesn't block release anymore: the Schwab integration is quirky enough (masked errors, symbol drift, date-range gotchas — see `SCHWAB_API_READINESS.md`) that someone else running this will hit the same walls this session-by-session debugging worked through, and won't get hand-held through them. That's now stated plainly in the public README instead of being a reason to stay private.

**SIGSEGV crash bug — audited 2026-10-11, likely fixed, not re-proven live.** Crashed once during a live session (2026-09-08), thread-safety issue from concurrent Schwab-polling loops mutating a shared dictionary, never root-caused at the time. Code audit found every caller touching `MarketDataService`'s state is `@MainActor`-isolated (`SchwabService`, `LiveTapeService`, `SignalScanner`, `ExitSignalService`, `SignalMonitor`), and `SchwabService.subscribeToQuotes` already explicitly hops via `MainActor.run` before delivering quotes, with a comment in the code naming this exact crash. The race condition this needed shouldn't be reachable anymore. Per this file's own live-evidence rule, not marked fully closed until re-confirmed against real multi-hour live-session use - a one-time race isn't something to force-reproduce on demand.

- "Good developer / institutional-grade" here still means correctness, reliability, and evolvability, not hand-holding onboarding for strangers — that hasn't changed. What changed is willingness to let people see the rough edges along with the real parts, instead of waiting for it to be finished.

## Rules for working in this repo

- **Don't ask permission repeatedly. Execute.** Michael is the director; make
  the call, build it, and let him redirect if it's wrong. Re-asking "do you
  want A or B" after he's already told you to build something is a tangent,
  not caution.
  - **This covers building, not claiming fixed.** Move without asking
    permission on implementation calls. Never extend that to skipping the
    multi-minute live-evidence rule below — "I built it and it should work"
    and "I watched it work" are different sentences, say the one that's true.
- **This project is a plain, manually-maintained `.xcodeproj`, not
  XcodeGen.** There is no `project.yml` here (that pattern is from a
  different, unrelated project). Any new Swift file must be explicitly
  registered in `Steel_Trading_Desk.xcodeproj/project.pbxproj` or the build
  will fail with "cannot find X in scope" even though the file exists on
  disk. Use the `xcodeproj` Ruby gem (`gem install xcodeproj --user-install`
  if not already present) to add file references + target membership safely
  — do not hand-edit `project.pbxproj` text directly.
- **Verify the build after every real code change**, via
  `./scripts/run_local.sh` (builds, kills any running instance, relaunches
  with `.env` credentials actually inherited — `open`-ing the `.app` does not
  forward shell env vars, a real macOS quirk, not a bug to "fix").
- **Show the real error, never a paraphrase.** This was the root cause of a
  year of stuck OAuth debugging — `SchwabService` was pattern-matching
  Schwab's actual response into a canned guess and discarding the real text.
  Any new error-surfacing code in this app follows the same rule going
  forward: always include Schwab's (or whatever service's) literal response
  text, not a category label.
- **Verify Schwab claims against live traffic, not memory.** Symbol
  conventions, field names, and endpoint shapes drift or were guessed wrong
  originally (`$VIX.X` was never valid; `$VIX` is). When something looks
  like a Schwab data-shape problem, get the raw response body into an error
  message and read it, don't guess again.
- **Matching threshold NUMBERS is not the same as matching the STRATEGY.**
  Found 2026-09-08: `StrategySpec`'s ratio/volume-threshold/time-window
  numbers matched `docs/trading docs/thinkorswim_complete_setup_2026.md`
  exactly, but the actual live CALCULATIONS didn't — the volume gate
  compared today's cumulative volume to a 20-day daily average instead of
  the doc's real formula (current 5-min bar / 30-bar average), and pattern
  confirmation, key-level confirmation, and the arrow signal were never
  computed in live mode at all: they silently carried forward whatever was
  last typed into the Manual Tape sheet, forever, defaulting to none/false
  when nothing had ever been typed. A fully-built `ArrowSignalDetector` sat
  dead in the codebase, called from nowhere. This is worth a standing
  check: when touching any gate, ask "does this actually run against live
  data every poll, or does it silently no-op and inherit a stale/default
  value?" — a gate that only ever reads `previous?.field ?? default` is
  not live, no matter how correct its threshold number is.
- **If the UI can't independently verify a number, it isn't proof.**
  Found same day: the VWAP gate only ever stored/showed a category
  (ABOVE/BELOW/AT), never the actual dollar VWAP value, so there was no way
  to check it against ThinkOrSwim's own VWAP line — "trust me" instead of
  "here's the number, check it yourself." Same root habit as the
  `Locked until X passes` checklist text, which hid gate values the app
  had already computed (proven by the RAW READ panel showing them) behind
  vague copy instead of just showing them with a "moot for now" qualifier.
  Michael's framing: traders want cockpit instruments, not a verdict — show
  the real number and let it speak, don't just assert a conclusion.
- **Verify live-data fixes with real multi-minute evidence before saying
  "fixed."** Three separate "should be fixed now, go check" claims turned
  out false in a row on 2026-09-08 before the actual root cause (Schwab's
  `pricehistory` endpoint returning the last *complete* trading day instead
  of today's, resolving to the previous Friday right after the Labor Day
  holiday) was found via raw diagnostic logging, not guessing. Sample the
  actual persisted value 3+ times across a window long enough to guarantee
  it should have changed before calling anything fixed.
  - **Every real gate bug gets a fixture, not just a fix.** When a live-data
    bug is found and fixed (wrong volume formula, dead detector, etc.),
    capture the raw data that exposed it and add it as a replay case run
    offline via Settings → AUDIT (or a CLI equivalent) — so a future change
    that reintroduces the same bug gets caught before market hours, not
    during them.
- **One punch list.** Not a hierarchy of them scattered across docs — see
  below. Add to it, check items off it, don't spin up parallel tracking.
- **Design preferences (Michael's calls, keep applying these):**
  - Whole containers are the tap target, not a boxed pill/button floating
    inside one. "SECOND READ" / "TRADE JOURNAL" style sections: the entire
    row opens the thing on click; a trailing chevron is the only affordance
    needed. Don't write "OPEN" as a bordered label — it reads as decoration,
    not a control.
  - Watch the `Color.clear` hit-testing trap: a `Button` label with a
    transparent background does not reliably register taps in SwiftUI
    without an explicit `.contentShape(Rectangle())`. Add it to every custom
    button whose unselected/inactive state has no real background fill —
    this bit the chart timeframe buttons on first pass.
  - Settings (dense, text-heavy) gets bumped type size
    (`settingsLabelFont`/`settingsValueFont` in `DesignSystem.swift`) for
    readability. The main TradingDashboard's density is deliberate and
    already praised as good — don't casually bump its base `labelFont`
    globally; scope any dashboard-specific size bump narrowly (e.g. the
    chart toolbar got bumped to `captionFont` on its own, not the whole
    dashboard).

## Checkpoint: 2026-09-07

Everything below marked `[x]` is real, built, and either verified live by
Michael or (for the two items explicitly flagged) still pending its first
live test. Tagged in git as `checkpoint-2026-09-07-pre-first-trade` — the
known-good point to return to if anything goes sideways once real trading
starts. The next real milestone isn't a code change: it's Michael's first
actual live trade, which is also the first live test of the contract
suggestion and the alerting system under real conditions.

## Punch list

Tiered by what breaks if ignored — apply this to new items going forward;
existing items below are tagged where it matters, nothing removed or
reordered:
- **P0 — safety/correctness, blocks trusting a live signal:** crashes,
  unverified live paths anything close to the contract suggestion or gate
  math touches.
- **P1 — real but not trade-blocking:** UX, display bugs, dead code,
  unconfirmed-but-non-urgent behavior.
- **P2 — polish/scope, do when P0/P1 are clear.**

- [x] **Second Read / Prompt Desk redesign** — raised 3x by Michael. Fixed
  in two passes: (1) visual rebuild to match SystemsPanel's flat
  hairline-bordered look instead of the old generic-iOS styling, plus a
  NavigationView bug that made the sheet render as a tiny cramped box on
  macOS; (2) the real gap underneath the styling — a "CURRENT TAPE" panel
  now always shows a real, copyable prompt built from live data, not gated
  to the ~4 narrow scheduled windows/day like everything else in the
  schedule list.
- [x] Chart interactivity confirmed working live by Michael: real timeframe
  switching (1m/5m/15m/1H), VWAP/SMA20/SMA50/VOL toggles, 1D correctly shown
  disabled (no daily-candle data source exists — would need
  `fetchDailyCandles` wired into a shared snapshot to ever be real). Two
  real bugs found and fixed along the way: (1) unselected timeframe buttons
  sat on `Color.clear` backgrounds, which silently don't register taps in
  SwiftUI without `.contentShape` — every button now has one explicitly;
  (2) the chart's x-axis was the one timestamp display in the whole app
  that didn't force `America/New_York`, rendering in the device's local
  timezone instead of market time — fixed via `Date.FormatStyle(timeZone:)`.
- [x] Found and fixed a real P&L display bug (not part of the chart work,
  found while auditing the right rail field-by-field): `Trade.unrealizedPnL`
  already applies the 100-share/contract multiplier, but 4 separate display
  spots (NEXT MOVE's OPEN badge + per-trade rows, on both Mac and phone
  layouts) divided it by 100 again — a $50 real move was reading as $0.50.
  Fixed all four to match what Trade Journal shows for the same trade.
- [x] Volume panel's 200% threshold line had no direct label (only small
  header text) — added a "200%" annotation right on the dashed line.
- [ ] **[P1]** Verify Trade Journal end-to-end with a real trade: entering a
  trade should now record a `JournalEntry` (`TradeJournal.record`,
  previously dead code — nothing ever called it) and capture a real
  screenshot of the desk (`TradeEvidenceCapture`, paired by
  `idempotencyKey`). Closing a trade should mark win/loss + P&L
  (`TradeJournal.close(idempotencyKey:)`, also previously dead). Settings →
  rail → TRADE JOURNAL → OPEN to review.
- [ ] **[P2]** Add a general-purpose screenshot command (top menu bar item,
  not tied to trade entry) — Michael asked for this separately from the
  trade-journal auto-capture; not yet built.
- [ ] **[P2]** macOS widget next to Weather — scoped in
  `docs/WIDGET_SCOPE.md`, needs an App Group + new Widget Extension target,
  not started.
- [x] Real options-chain fetch + contract suggestion wired into NEXT MOVE.
  The instant all five gates clear, the desk fetches a real Schwab chain and
  shows the actual contract (strike/expiration/delta/ask/count/cost) using
  `OptionSelector.suggest(side: .put, ...)` (fade-only, always puts) sized
  off `StrategySpec`'s own audited tier table. **[P0] Still unverified
  against live Schwab traffic as of writing** — first real "CLEARED" moment
  during market hours is the actual test. If the chain JSON doesn't match
  the assumed shape, it'll show the raw Schwab response as the error text
  (same pattern as every other Schwab error here) rather than a wrong
  contract — watch for that the first time this actually fires live.
- [ ] **[P1]** Confirm whether Schwab actually rotates the refresh token
  with a fresh 7-day window on each silent refresh, or hard-expires 7 days
  after original auth regardless. Unconfirmed — only observable by watching
  real usage over the next week or so.
- [x] Schwab OAuth actually connects and live quotes parse correctly
  (2026-09-07) — see `docs/SCHWAB_API_READINESS.md` for the full writeup.
- [x] **2026-09-08 first live-market session — real bugs found and fixed
  while watching real trading hours, not in the abstract:**
  - Volume gate was frozen (Schwab `pricehistory` with `periodType=day,
    period=1` returns the last *complete* day, not today — resolved to the
    prior Friday right after Labor Day) and used the wrong formula (20-day
    daily average instead of the doc's 5-min-bar/30-bar-average). Both
    fixed: `fetchRecentCandles` now pins explicit `startDate`/`endDate` to
    today's real ET date plus a defensive same-day filter; volume is
    computed from the same live candles as the chart, matching the doc's
    formula exactly.
  - Pattern confirmation, key-level confirmation, and the arrow signal were
    never computed live — `LiveTapeService` silently carried forward
    whatever was last typed into Manual Tape, forever. A complete,
    well-built `ArrowSignalDetector` sat wired to nothing. All three now
    compute for real off live candles every poll.
  - VWAP only ever showed ABOVE/BELOW/AT with no underlying number to check
    against ThinkOrSwim — `MarketDataEntry.vwapValue` now carries the real
    dollar figure everywhere VWAP is shown.
  - "Locked until X passes" checklist copy hid gate values the app had
    already computed — now always shows the real number with a "moot for
    now" qualifier when an earlier gate hasn't cleared, keeping the
    priority-order discipline the doc itself recommends without hiding data.
  - Renamed the bare "R"/"RATIO" label to "VXX/VIX" everywhere (ticker
    strip, Order of Attack, RAW READ) — was ambiguous.
  - Added a real connectivity indicator + BID/ASK to the main ticker strip
    (previously buried in a tiny footer or Settings) and disabled
    `URLCache` on every Schwab market-data request (was serving stale
    cached history responses).
  - **[P0, 2026-09-08] Found; [audited 2026-10-11, likely fixed, see top of file]:** a real `SIGSEGV` crash in
    `MarketDataService.handleQuoteUpdate` (called from the older
    `SchwabService.subscribeToQuotes`/`subscribeToMarketData` path used by
    `SignalScanner`/`ExitSignalService`) — a thread-safety bug from a
    Dictionary mutated concurrently by two independent Schwab-polling
    loops (that legacy one plus `LiveTapeService`'s own). Crashed once
    during the session at 3:02 PM; relaunched immediately, not
    investigated further at the time under time pressure. Full code audit
    a month later found every caller actor-isolated and the known race
    already closed by an explicit `MainActor.run` hop - see the
    "SIGSEGV crash bug" note near the top of this file for the real
    detail. Not re-verified against a live multi-hour session yet.
  - [x] Resolved (Michael's explicit call, later the same day):
    `TimeWindowInput.isVXXEntryWindow` no longer hard-blocks everything
    except the three anchor windows. "The time frames aren't mandatory but
    optimal... this can run as long as the market is open... but certain
    time frames are weighted differently" — now every window except
    pre-market/after-hours is alertable, and every off-anchor window
    (open/lunch/afternoonFlex/close) requires the same 300% volume bar
    Institutional already does, instead of a fabricated confidence score.
    Updated together: `TimeWindowInput` in `ManualDataEntryView.swift`,
    Angela's `windowChecks()`, and both source docs
    (`thinkorswim_complete_setup_2026.md`, `vxx_trading_prompts_2026.md`)
    with an explicit dated revision note rather than a silent rewrite.
    Real case that prompted it: `docs/trading docs/fails/
    fail-01-2026-09-08-afternoon-flex-block.md`.
- [x] Hardened live-feed alerting: debounced disconnect/reconnect
  notifications (2 consecutive failed polls before alerting, not 1) +
  `ProcessInfo.beginActivity` to stop the Mac sleeping while Live Tape is on.
- [x] Dead code removed: `AppConfig.apiKey` (written 3x, read 0x),
  `AppConfig.baseURL`/`.streamURL`/`.clientId` legacy aliases,
  `.env.example`'s unused Finnhub/Polygon lines.
- [x] Settings screen decluttered: removed a fully redundant DATA card
  (duplicated the header pill + SCHWAB card's own status), collapsed the
  Schwab manual-fallback controls behind a closed-by-default disclosure,
  bumped Settings-only type size for readability.
- [x] Prompt Desk had no close button on macOS (`.sheet` doesn't auto-add
  one) — fixed. Strategy Audit's "RUNNING" state flashed for one frame and
  looked fake since the check is instant — added a real minimum-visible
  duration.
- [x] **2026-11-29 24x5 Extended-Hours / GTH Upgrade, Paris Timezone Hardening, & Repo Bloat Purge:**
  - **24x5 Market-Microstructure Regimes (`StrategySpec.OptionsSessionRegime` + Settings -> CLOSE `24x5 Extended Watch`):** Models the actual 2026 venue split rather than pretending `VXX` options trade overnight: `VXX` EXTO shares trade 24/5 (`Sun 20:00 – Fri 20:00 ET`), Cboe proprietary index options (`$VIX`, `$SPX`, `XSP`) trade Overnight GTH (`20:15 – 09:25 ET`) + RTH (`09:30 – 16:15 ET`) + Curb (`16:15 – 17:00 ET`), while multi-listed `VXX` / `SPY` ETF options trade ONLY RTH (`09:30 – 16:15 ET`) + Early Morning GTH (`07:30 – 09:25 ET`, limit orders only, `10%` spread gate, `350%` volume bar, `25%` size cap).
  - **Fail-Closed Overnight Option Chain Guard (`OptionSelector.chainAvailability`):** Refuses to suggest a `VXX` put off frozen `16:15 ET` closing `/chains` quotes between `16:15` and `07:30 ET`, surfacing the exact active venue status (`VXX EXTO shares + Cboe VIX/SPX GTH`) instead.
  - **Continuous Extended Candle Warmup + Session-Clean VWAP (`SchwabService`):** Enables `needExtendedHoursData=true` and continuous overnight lookback across midnight when `24x5 Extended Watch` is on (preventing 30-bar 5m volume and `SMA50` starvation at `00:05`, `07:30`, and `09:30 ET`), while anchoring RTH VWAP strictly to `09:30 ET` during regular hours so `vwapValue` matches ThinkOrSwim's RTH VWAP line.
  - **Paris / Global Timezone Invariance:** Pinned `OptionSelector.daysUntil`, `SchwabService.fetchOptionsChain`, `AppConfig.CloseManagement`, `Date+Trading`, and `StrategyAuditor` to `StrategySpec.easternCalendar` (`America/New_York`), eliminating the `-1 DTE` / wrong-day bug between `18:00` and `23:59 ET` (`00:00 – 05:59 CET` in Paris).
  - **Repo Bloat Purge (`3.66 MB` removed):** Deleted 10 unreferenced dead Swift files (`DisclaimerView`, `OnboardingView`, `ArcadeEnergyService`, `AlertView`, `OptionsCalculator`, `SignalEntry`, `OrderTypes`, `OrderService`, `NotificationService`, `SchwabModels`), removed `app_store_assets/`, App Store submission docs, `steel-boiler-room.html`, and 3 duplicate `.md.pdf` exports, and migrated `AGENTS.md` -> `GEMINI.md` (+ symlink).
- [x] **2026-11-29 Joint-Probability Signal Recall Fixes, 1-Click ToS Execution, & Zero-Expiry Mac Reinstall:**
  - **Closed 5 Silent False-Negative Gate Bugs:** (1) Fixed `CandlestickPattern.detectShootingStar` / `detectHangingMan` / `detectHammer` returning `shadowRatio = 0` on zero-body pin-bars (`open == close`); (2) fixed `detectDoji` rejecting Gravestone/Dragonfly Dojis (`lowerShadow == 0`); (3) fixed `detectBearishEngulfing` requiring strict overnight-style gap-up (`current.open > prior.close`) on continuous intraday 1m/5m bars where `open == prior.close`; (4) fixed `:00/:05/:10` 5-minute bucket-rollover amnesia in `LiveTapeService.volumePercent` + evaluated both 5m primary and 1m precision completed/forming bars in `liveGateReadout`; (5) wired session spike-high (`>= 99.6%` of intraday high), over-VWAP extension (`>= +0.75%`), `SMA20`/`SMA50`, and whole-dollar strike magnets into `keyLevelConfirmed`. *(Superseded 2026-12-31 on `gate-fixes`: `volumePercent` now evaluates closed 5-minute bars only (`timestamp + 300 <= now`), and VXX Gate 4 requires overhead resistance (`isNearResistance`, session high, or `>= +0.75%` above VWAP); SPY keeps the full bidirectional `keyLevel` logic.)*
  - **4-of-5 `STALKING` Pre-Alert & Chain Pre-Staging + 1-Click ToS Order Ticket:** Fires a `.watch` alert and pre-fetches `/chains` the moment Gates 1-4 clear (`STALKING 4/5`), adds `OptionSelector.suggestWithFallback` (`1-10 DTE` doc band badge when `3-7 DTE` is empty), and adds `COPY TOS ORDER` (`BUY +N VXX ... LMT`) + `LOG ENTRY` buttons directly inside `NEXT MOVE`.
  - **Schwab 7d Refresh-Token Countdown & Zero-Expiry Mac `.app` Bundler:** Tracks `AppConfig.Schwab.refreshTokenExpiresAt` (`7d` hard TTL) with a 1-click `Renew 7d OAuth Window` button in `Settings -> SCHWAB`, and upgraded `scripts/run_local.sh` (`--install-only` / launch) to build via `xcodebuild` or `swiftc` (`CommandLineTools`), strip expired iOS `embedded.provisionprofile`, and install a permanent ad-hoc signed `/Applications/Steel Trading Desk.app`.
  - **Cockpit UI Copy Pass:** Stripped multi-sentence prose, repeated `"Doesn't matter yet..."` gate suffixes, onboarding/explainer paragraphs (`SECOND READ`, `TRADE JOURNAL`, `ANGELA`), and Manual Feed's App Store `educationalHeader` card down to single-line instrument telemetry (`142% · need ≥200%`, `MORN · 100% size · 85%`, `N LOGGED`).