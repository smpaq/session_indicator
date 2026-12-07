# CME Trading-Day Boundary Indicator

A single-file MetaTrader 5 custom indicator that marks each CME trading-day rollover on intraday charts (M1 through H1). It detects the daily maintenance-halt gap directly from bar open times, so no exchange clock, timezone, or DST logic is involved.

See [docs/specs.md](docs/specs.md) for the complete specification.

## Install and compile

1. In MetaTrader 5, choose **File → Open Data Folder**.
2. Copy `CME_Session_Boundary.mq5` into `MQL5/Indicators/`.
3. Open the file in MetaEditor and press **F7** (Compile), or compile from a shell with `MetaEditor64.exe /compile:<path-to-file>`.
4. In MT5, open the **Navigator** (Ctrl+N), right-click **Indicators**, and choose **Refresh**.

The generated `.ex5` and compiler `.log` files are ignored by git.

## Attach

1. Open an MNQ chart on H1 or lower.
2. Drag **CME_Session_Boundary** from the Navigator onto the chart, or double-click it.
3. No inputs are required; lines appear immediately.

## Behavior

- Scans the newest 30 calendar days of bars.
- For each consecutive bar pair, computes `gap - chart timeframe`. An excess of **45 minutes or more** marks the later bar as a rollover.
- Draws one `OBJ_VLINE` at that bar's open time (server time, no conversion), named `CME_SESSION_YYYYMMDD_HHMM`.
- Lines are black, dashed, 1 px wide, foreground, non-selectable, and hidden from the object list.
- Rescans on initialization, a bar-count change, a newest-bar open time change, or a history reload (`prev_calculated` resetting from a positive value to zero), not on every tick.
- After each rescan, reconciles its objects: any `CME_SESSION_` object that does not correspond to a currently detected rollover is removed. This removes lines whose gaps disappeared after history was backfilled or corrected, as well as lines older than the lookback.
- Removes all `CME_SESSION_` objects when the indicator is deleted.

## Limitations

- **H2, H4, and higher timeframes are a silent no-op.** A bar longer than the 60-minute halt hides the daily gap; detecting only weekend and holiday gaps would be misleading. On these timeframes the indicator removes any prior `CME_SESSION_` objects and draws nothing.
- **Do not attach multiple copies of this indicator to the same chart.** Object names and prefix cleanup are chart-global, so copies would overwrite or delete each other's lines.
- Lookback, threshold, colors, and line style are fixed. There are no inputs.
- No holiday or early-close calendar. Any gap with at least 45 minutes of excess produces a line, including data outages.
- Intended for products with a 60-minute daily halt and servers whose UTC offset is a whole hour.
