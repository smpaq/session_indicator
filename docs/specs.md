# CME Trading-Day Boundary Indicator — Specification

**Status:** Draft for implementation  
**Platform:** MetaTrader 5 (MQL5 custom indicator)  
**Target instrument:** MNQ (Micro E-mini Nasdaq-100), CME  
**Version:** 1.0

---

## 1. Summary

A custom MetaTrader 5 indicator that draws a single vertical line at the start of each CME trading day on an MNQ chart.

The indicator detects the daily CME maintenance halt directly from the bar sequence. It does not calculate exchange time, server time, timezone offsets, or daylight saving transitions. The line style is fixed: vertical, black, dashed, 1 px. There are no inputs, labels, alerts, or session boxes.

---

## 2. Background and rationale

- CME equity index futures, including MNQ, halt daily from 16:00 to 17:00 CT.
- MT5's built-in period separators are anchored to server midnight (00:00 server time). There is no setting to move them to the CME trading-day boundary.
- MT5's chart time axis is bar-indexed. Periods with no ticks are compressed, so the halt is not shown as empty space.
- On the target 1-minute chart, the halt appears as a clean gap in bar open times:
  - A bar opens at 21:59 server time.
  - No bars exist between 22:00 and 22:59.
  - The next bar opens at 23:00 server time.
- That gap is sufficient to identify the rollover. Because the detection reads the data rather than converting clocks, it is automatically correct across server timezone changes and DST transitions.

---

## 3. Goals

- Mark every CME trading-day rollover on an MNQ chart.
- Work on all intraday timeframes up to and including H1 without configuration.
- Remain correct across DST changes and on any server timezone whose offset is a whole hour.
- Keep the implementation small, fast, and low-maintenance.

---

## 4. Non-goals for v1

- H2 and H4 chart support.
- Configurable line color, style, width, lookback, or threshold.
- Labels, alerts, session boxes, or session ranges.
- Exchange holiday or early-close calendar.
- Exact intra-bar placement on timeframes above H1.
- Support for products whose maintenance halt is not 60 minutes.
- Multi-symbol or multi-session profiles.

---

## 5. Scope

- **Platform:** MetaTrader 5 custom indicator.
- **Symbol:** Any symbol, intended for MNQ. No symbol-name filter is required.
- **Timeframes:** All MT5 intraday timeframes of one hour or less. This includes M1, M2, M3, M4, M5, M6, M10, M12, M15, M20, M30, and H1.
- **Lookback:** 30 calendar days from the newest bar.
- **Inputs:** None.
- **Above H1:** The indicator must draw nothing. See Section 8 for why.

---

## 6. Definitions

- **Bar open time:** The timestamp assigned to a bar by MT5.
- **Normal interval:** The chart timeframe duration in seconds.
- **Gap:** The difference between the open times of two consecutive bars.
- **Excess:** The gap minus the normal interval.
- **Session break:** A gap whose excess is at least 45 minutes.
- **Rollover bar:** The later bar in a qualifying consecutive pair, i.e. the first bar after the break.
- **Halt:** The CME equity index daily maintenance halt, 16:00–17:00 CT. This is context only; it is not computed by the indicator.
- **Server time:** The time displayed by MT5 on the chart. All timestamps in this specification are server time unless marked CT.

---

## 7. Detection rule

For each pair of consecutive bars, `prev` and `next`:

1. Compute `gap = next.time - prev.time`.
2. Compute `excess = gap - timeframe_seconds`.
3. If `excess >= 45 minutes`, classify `next` as a rollover bar.
4. Draw one vertical line at `next.time`.

Additional rules:

- Skip the first bar in the available series because it has no predecessor.
- Use the bar open times exactly as stored by MT5. Do not convert timezones.
- Do not draw at the start of the gap; draw only at the first bar after it.
- A qualifying gap at the live edge of the chart produces a line as soon as the first bar after the gap exists.

---

## 8. Threshold rationale

The halt is 60 minutes long. On a timeframe that aligns with the halt, the expected gap between bar open times is:

`timeframe + 60 minutes`

The detection threshold is:

`timeframe + 45 minutes`

This leaves a 15-minute cushion for bar alignment and timing, while still requiring at least 45 minutes of missing time. The cushion prevents small data holes from being classified as session breaks.

| Timeframe | Normal interval | Expected halt gap | Threshold |
|---|---:|---:|---:|
| M1 | 1 min | 61 min | 46 min |
| M5 | 5 min | 65 min | 50 min |
| M15 | 15 min | 75 min | 60 min |
| M30 | 30 min | 90 min | 75 min |
| H1 | 60 min | 120 min | 105 min |

The 15-minute cushion is a design choice, not a CME constant. For MNQ's 60-minute halt, any margin roughly between 30 and 55 minutes behaves the same.

### 8.1 Why H2 and H4 are excluded

On H2 and H4, one bar is longer than the 60-minute halt. The bar containing the halt also contains ticks from before or after the halt, so that bar exists and the sequence of bar open times has no hole. The daily rollover is therefore invisible to this detector.

Without an explicit guard, the indicator would still detect the weekend and holiday gaps on H2/H4 because those gaps are longer than a bar. That would produce Sunday/holiday lines but no daily rollover lines, which is misleading. Therefore:

- **The indicator must no-op on any timeframe above H1.**
- On initialization at H2 or higher, it must remove its own previously drawn objects and draw nothing.

---

## 9. Behavior

### 9.1 Initialization

- Remove any stale objects carrying the indicator's prefix.
- Record the current bar count and newest bar time.
- If the chart timeframe is above H1, stop after cleanup and draw nothing.
- Otherwise, scan the available history within the lookback window and draw qualifying lines.

### 9.2 Updates

Rescan when either of these is true:

- The total bar count has changed.
- The newest bar's open time has changed.

Do not rescan on every tick.

A rescan processes consecutive bar pairs from the oldest bar within the 30-day lookback through the newest bar. Lines are created or refreshed idempotently. Lines older than the lookback start are removed. After scanning, remove any prefix object within the lookback that does not correspond to a detected rollover time.

A full rescan of 30 days of M1 bars is acceptable once per new bar. It must not run on every tick.

### 9.3 Timeframe or symbol change

MT5 reinitializes the indicator. Cleanup and redraw must occur using the same initialization path.

### 9.4 Removal

On deinitialization, delete all objects carrying the indicator's prefix. Do not delete or modify any other chart object.

### 9.5 Repainting

Do not reposition existing historical lines. Bar open times are fixed once a bar exists. A line appears when its rollover bar first appears.

---

## 10. Object model

- **Type:** Vertical line object.
- **Time:** The rollover bar's open time.
- **Color:** Black.
- **Style:** Dashed.
- **Width:** 1 px. If the platform fixes vertical-line width at 1 px, that satisfies the requirement.
- **Ray:** Not applicable to a vertical line.
- **Selectable:** No.
- **Hidden from the object list:** Optional; recommended.
- **Background:** Draw in the foreground.
- **Name format:** `CME_SESSION_YYYYMMDD_HHMM`, using the rollover time.
- **Prefix:** `CME_SESSION_`.
- **Uniqueness:** One object per rollover time. If an object with the same name already exists, update its properties instead of creating a duplicate.
- **Cleanup scope:** Only objects with the prefix may be deleted.

---

## 11. Lifecycle and state

The implementation should keep at least:

- The last observed total bar count.
- The last observed newest bar open time.
- The lookback start time.

Processing outline:

1. On the first calculation after initialization, perform a full scan.
2. On later calculations, compare the bar count and newest bar time with the stored values.
3. If either changed, perform a full scan.
4. During a scan, skip the first bar.
5. For each qualifying pair, create or refresh the line at the later bar's time.
6. After scanning, remove prefix objects whose time is earlier than the lookback start.

If history is partially loaded, scan what is available. A later bar-count change triggers another scan and fills in the missing lines.

If the bar count is zero, return without drawing.

---

## 12. Edge cases

- **Weekend gap:** Qualifies. Produces a line at the Sunday open. This is intended because it is a trading-day rollover.
- **Holiday or early close:** Produces a line at the next open if the resulting gap qualifies. No exchange calendar is used. This is acceptable for v1.
- **Data outage longer than the threshold:** Produces a line. This is a known false positive and is accepted for v1.
- **Bars printed during the halt:** May split the gap and suppress detection. The target feed does not do this; see Section 13.
- **First bar of the loaded history:** Skipped.
- **Duplicate rollover time:** Idempotent via the object name.
- **Multiple charts:** Objects are per-chart; no cross-chart interference.
- **Indicator removed:** Its lines are removed.
- **Timeframe above H1:** No objects are drawn, including weekend or holiday lines.
- **Switching from M1 to H4:** Existing prefix objects are removed during initialization and nothing is redrawn.
- **Switching back to M1:** Prefix objects are removed and the normal scan redraws them.
- **Very short history:** No lines and no error.

---

## 13. Assumptions

- The MNQ feed prints no bars during the 16:00–17:00 CT halt. This was confirmed on the target 1-minute chart: a bar opens at 21:59 server time and the next at 23:00 server time, with nothing between.
- The halt duration is 60 minutes.
- The server's UTC offset is a whole hour, so the halt aligns with the bar grid on intraday timeframes. This holds for the target server, where the halt appears as 22:00–23:00 server time.
- The indicator is attached to the intended MNQ chart. No symbol-name check is required.
- MT5 positions chart objects by bar. Coarse placement on timeframes above H1 is out of scope.

---

## 14. Acceptance criteria

1. On an MNQ M1 chart with at least 30 days of history, a black, dashed, 1 px vertical line appears at 23:00 server time after every 21:59-to-23:00 gap.
2. The weekly pattern is five lines: Sunday, Monday, Tuesday, Wednesday, and Thursday at the post-halt open. No Friday 23:00 line exists.
3. A line appears at the Sunday open after the weekend gap.
4. The same line times appear on M5, M15, M30, and H1 charts at the first bar after each qualifying gap.
5. On H4 and H2 charts, the indicator draws zero objects and produces no errors. It must not draw weekend-only lines.
6. Switching M1 → M5 → M1 does not create duplicates. Line count and positions remain stable.
7. Switching symbols or reloading history does not create duplicates or leave stale lines.
8. Removing the indicator removes every object with the `CME_SESSION_` prefix and leaves all other chart objects untouched.
9. No line older than 30 days from the newest bar remains.
10. No full-history rescan occurs on every tick. Rescans occur only on initialization, bar-count change, or newest-bar-time change.
11. The line style is black, dashed, 1 px, vertical, and non-selectable.
12. Initial drawing on 30 days of M1 history completes without a noticeable delay.

---

## 15. Out of scope and future extensions

### 15.1 H2/H4 support via M1 data

A future version could support higher timeframes by:

- Detecting the halt gap on M1 data, where the 60-minute hole is always visible.
- Taking the first M1 bar after the gap as the rollover timestamp.
- Drawing the line on the current chart at the bar containing that timestamp.

This preserves the data-driven, DST-proof approach. Placement on H2/H4 remains coarse because MT5 objects anchor to bars; the line marks the containing bar, not an exact intra-bar time.

### 15.2 Other possible extensions

- Configurable color, style, width, lookback, and threshold.
- Labels or alerts.
- Session boxes or session high/low ranges.
- Exchange holiday and early-close calendar.
- Products with different halt durations.
- Multi-symbol session profiles.
- Timezone-based conversion as an alternative detection method.

---

## 16. Constants for v1

- Lookback: 30 calendar days.
- Gap margin: 45 minutes.
- Object prefix: `CME_SESSION_`.
- Object time format: compact sortable timestamp, `YYYYMMDD_HHMM`.
- Line color: black.
- Line style: dashed.
- Line width: 1 px.
- Inputs: none.

---

## 17. Open items

- Confirm that the target MT5 build supports dashed styling on vertical lines. If it does not, use the closest available 1 px style and document the deviation.
- Decide whether to emit a one-time log message when the chart timeframe is above H1. Default recommendation: silent no-op, because the indicator is intentionally scoped to M1–H1.

---

## Appendix A — Reference trace

### M1, target server

Observed bars:

`..., 21:58, 21:59, 23:00, 23:01, ...`

- Gap between 21:59 and 23:00: 61 minutes.
- Normal interval: 1 minute.
- Excess: 60 minutes.
- Threshold excess: 45 minutes.
- Result: line at 23:00 server time.

### H2, target server

Observed bar opens:

`..., 20:00, 22:00, 00:00, ...`

- The 22:00 bar covers 22:00–23:59 and contains post-halt ticks from 23:00 onward.
- Bar-open spacing is the normal 120 minutes.
- Result: no daily-halt gap, no line. The indicator must be disabled above H1 to avoid drawing only the weekend/holiday gaps.

### H4, target server

Observed bar opens:

`..., 16:00, 20:00, 00:00, ...`

- The 20:00 bar covers 20:00–23:59 and contains both pre-halt and post-halt ticks.
- Bar-open spacing is the normal 240 minutes.
- Result: no daily-halt gap, no line. The indicator must be disabled above H1.
