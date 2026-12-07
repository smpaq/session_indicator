# Review Report: CME Session Boundary Indicator

**Reviewed file:** `CME_Session_Boundary.mq5` at commit `5ff345a`  
**Specification:** `docs/specs.md` (v1.0 draft)  
**Review date:** 2026-12-06  
**Review type:** static code review. MetaEditor was not available in this environment, so the current file was not compiled or executed.

---

## 1. Executive summary

The implementation is a close, mostly faithful match to the specification. The core detection rule, threshold, lookback, H2/H4 guard, object model, lifecycle cleanup, and per-bar rescan throttling are implemented correctly. No compile-blocking issue or steady-state detection bug was found during static review.

One meaningful edge-case bug should be fixed before calling the implementation complete:

- **Stale lines can survive a history backfill or correction.** A rescan creates or refreshes lines for currently detected gaps, but it only removes lines that are older than the lookback. It never removes a non-expired line whose triggering gap has disappeared from the data.

Several smaller robustness improvements are also recommended:

- Treat MT5's `prev_calculated == 0` signal as a rescan trigger.
- Explicitly set the `time[]` array indexing direction.
- Validate object type before treating a same-named object as a vertical line.
- Add minimal error logging for object creation failures.

### Recommended disposition

| Priority | Item |
|---|---|
| Must fix | F1: Reconcile stale lines after history backfill/correction. |
| Should fix | F2: Rescan when `prev_calculated == 0`. |
| Should fix | F3: Explicitly call `ArraySetAsSeries(time, false)`. |
| Optional | F4: Validate object type and property reads. |
| Optional | F5: Log object creation failures and consider retrying. |
| Optional | F6: Clean prefix objects when the bar count drops to zero. |
| Documentation | F7: Document multiple-instance limitation and reconciliation behavior. |

---

## 2. Specification conformance

| Requirement | Status | Notes |
|---|---|---|
| Detection rule (§7) | Pass | Computes `gap - timeframe_seconds`; classifies `excess >= 45 minutes`; draws at the later bar; skips the first bar. |
| Threshold (§8) | Pass | `CME_GAP_MARGIN_SECONDS` is 45 minutes; comparison is inclusive. |
| Timeframe scope (§5, §8.1) | Pass | `PeriodSeconds(_Period) > 3600` is a silent no-op; M1 through H1 work. |
| Lookback (§11, §16) | Pass | 30 days from the newest bar; expired prefix objects are removed during a scan. |
| Object model (§10) | Pass | `OBJ_VLINE`, black, `STYLE_DASH`, width 1, foreground, non-selectable, hidden, correct name and prefix. |
| Uniqueness (§10) | Pass | Name is deterministic per rollover time; repeated scans update existing objects. |
| Lifecycle (§9) | Pass | Prefix cleanup on init and deinit; timeframe/symbol changes reinitialize and redraw. |
| Rescan gating (§9.2) | Pass | No scan on ordinary ticks; scans on initialization, bar-count change, or newest-bar-time change. |
| H2/H4 behavior (§8.1) | Pass | Initialization removes prefix objects; no lines are drawn above H1. |
| No inputs/labels/alerts (§4) | Pass | None present. |
| README | Pass | Accurately describes the current behavior. |
| Acceptance criterion 7 | **Caveat** | Symbol switches and ordinary reloads should be clean, but backfilled/revised history can leave stale lines. See F1. |

### Acceptance criteria status

| Criterion | Status | Comment |
|---|---|---|
| 1. M1 line at 23:00 after 21:59-to-23:00 gap | Pass | Detection formula and threshold are correct. |
| 2. Five lines per week, Sunday–Thursday, no Friday line | Pass | Weekend gap produces Sunday open; Friday close has no 23:00 bar. |
| 3. Sunday-open line | Pass | Weekend gap qualifies. |
| 4. Same times on M5/M15/M30/H1 | Pass | All listed periods divide 60 minutes cleanly. |
| 5. H2/H4 draw zero objects | Pass | Guard is present in both init and calculation paths. |
| 6. M1 → M5 → M1 has no duplicates | Pass | Prefix cleanup plus deterministic names. |
| 7. Symbol switch/reload leaves no stale lines | **Caveat** | A history backfill can leave a line whose gap no longer exists. |
| 8. Removal deletes prefix objects only | Pass | `OnDeinit()` calls `ObjectsDeleteAll(0, CME_PREFIX)`. |
| 9. No line older than 30 days | Pass | Age-based cleanup during each scan. |
| 10. No full scan per tick | Pass | State change guard is in place. |
| 11. Style is black, dashed, 1 px, vertical, non-selectable | Pass | All properties are explicitly set. |
| 12. Initial 30-day M1 scan is fast | Pass by inspection | About 40k iterations and a few dozen object operations. Runtime confirmation recommended. |

---

## 3. Findings

### F1 — Stale lines survive a history backfill or correction

**Severity:** Medium  
**Disposition:** Must fix (acceptance criterion 7)  
**Primary code:** `ScanBoundaries()` (lines 84–114), `DeleteExpiredBoundaryObjects()` (lines 45–57), `OnCalculate()` (lines 144–173)

#### Problem

`ScanBoundaries()` only calls `DrawBoundary()` for bar pairs that currently qualify as rollovers. `DeleteExpiredBoundaryObjects()` removes only objects whose time is older than the lookback start. There is no pass that removes a line that is still within the lookback but no longer corresponds to a detected rollover.

A realistic failure sequence:

1. The indicator attaches while history is partially loaded, or a temporary data hole exists.
2. A qualifying gap is detected and a line object is created.
3. MT5 later backfills the missing bars. The gap is gone.
4. `rates_total` changes, so `OnCalculate()` rescans.
5. The pair no longer qualifies, so no new line is drawn at that time.
6. The old line remains because its timestamp is still inside the 30-day lookback.

The line persists until it ages out of the lookback or the indicator is reinitialized. This conflicts with the intent of §11 and acceptance criterion 7 (“reloading history does not … leave stale lines”). It is especially relevant because the spec accepts data-outage false positives; if the missing data is later backfilled, the false positive should disappear.

Note that §9.2's literal deletion rule only mentions removing lines older than the lookback. This finding is based on acceptance criterion 7 and the partial-history guidance in §11. If the specification is treated as authoritative for implementation, add the one-sentence clarification suggested in §8 of this report.

#### Required behavior

After a full scan, the set of prefix objects must exactly match the set of rollover times detected within the current lookback. Any prefix object that is not in that set should be removed.

#### Recommended implementation

Collect the names of all detected lines while scanning, then prune prefix objects that are not in the detected set.

Illustrative helpers:

```mql5
bool ContainsBoundaryName(const string &names[], const string name)
  {
   for(int i = 0; i < ArraySize(names); ++i)
      if(names[i] == name)
         return true;
   return false;
  }

void PruneBoundaryObjects(const string &detected[])
  {
   for(int i = ObjectsTotal(0, -1, -1) - 1; i >= 0; --i)
     {
      const string name = ObjectName(0, i, -1, -1);
      if(StringFind(name, CME_PREFIX) != 0)
         continue;

      if(!ContainsBoundaryName(detected, name))
         ObjectDelete(0, name);
     }
  }
```

Modify `ScanBoundaries()` to collect names and prune after the loop:

```mql5
   string detected[];

   for(int i = start; i < rates_total; ++i)
     {
      const long gap    = (long)time[i] - (long)time[i - 1];
      const long excess = gap - timeframe_seconds;
      if(excess >= CME_GAP_MARGIN_SECONDS)
        {
         DrawBoundary(time[i]);

         const int n = ArraySize(detected);
         ArrayResize(detected, n + 1);
         detected[n] = BoundaryObjectName(time[i]);
        }
     }

   PruneBoundaryObjects(detected);
   ChartRedraw(0);
```

With this reconciliation pass, `DeleteExpiredBoundaryObjects()` becomes redundant because expired lines are also absent from `detected`. It can be removed, or retained as a defensive second pass. If retained, keep the delete loop safe by iterating downward as it does now.

#### Trade-off

If history is temporarily incomplete, a legitimate line that cannot currently be detected may be pruned and later redrawn when the missing history arrives. That is preferable to leaving stale lines indefinitely, and it is consistent with the specification's instruction to “scan what is available.” The redraw will occur on the next bar-count/`prev_calculated` change.

#### Acceptance criteria for the fix

- A prefix object within the lookback that does not correspond to a currently detected rollover is deleted after the next scan.
- Legitimate lines for still-qualifying gaps remain in place and are not recreated unnecessarily.
- A gap that disappears due to backfill no longer leaves a line.
- A line that becomes invalid only because history is temporarily partial may disappear temporarily and reappear when history is complete; this is acceptable.

---

### F2 — `prev_calculated == 0` is not used as a rescan trigger

**Severity:** Low to Medium  
**Disposition:** Should fix  
**Primary code:** `OnCalculate()` (lines 163–170)

#### Problem

The current rescan condition checks the initialization sentinel, `rates_total`, and the newest bar open time. MT5 explicitly sets `prev_calculated` to `0` when deeper history is loaded, gaps are filled, or price data otherwise changes. Usually `rates_total` changes in those cases, but relying only on the bar count and newest time is less robust than using the terminal's documented full-recalculation signal.

This is complementary to F1: even when a rescan is triggered, reconciliation is required to remove stale lines; `prev_calculated` ensures the scan is triggered for all relevant data changes.

#### Recommended implementation

Add `prev_calculated == 0` to the existing condition:

```mql5
   if(prev_calculated == 0 ||
      g_last_rates_total == -1 ||
      rates_total != g_last_rates_total ||
      newest_time != g_last_bar_time)
     {
      g_last_rates_total = rates_total;
      g_last_bar_time    = newest_time;
      ScanBoundaries(time, rates_total);
     }
```

Because the indicator returns `rates_total`, ordinary ticks should have `prev_calculated == rates_total`; this condition should not trigger a scan on every tick. Confirm this on the target MT5 build with a temporary scan counter or log message.

#### Acceptance criteria for the fix

- A history change sets `prev_calculated` to `0` and causes a full scan on the next calculation. The terminal may deliver multiple history-update events; multiple scans in that case are acceptable.
- Ordinary ticks within the same bar do not cause a scan.
- A new bar still causes a scan.

---

### F3 — The implementation relies on the default non-series array indexing

**Severity:** Low  
**Disposition:** Should fix  
**Primary code:** `OnCalculate()` (line 161), `ScanBoundaries()` (lines 89–104)

#### Problem

The code assumes `time[0]` is the oldest bar and `time[rates_total - 1]` is the newest. That is the current documented MT5 default for `OnCalculate()` arrays, so the implementation works today. However, MQL5 documentation recommends not depending on defaults and explicitly calling `ArraySetAsSeries()`.

#### Recommended implementation

Call this early in `OnCalculate()`, after the zero-bar and above-H1 guards but before `newest_time` is read:

```mql5
   ArraySetAsSeries(time, false);
```

This makes the indexing assumption explicit and preserves the current behavior. No other arrays are used by the indicator.

#### Acceptance criteria for the fix

- The code explicitly selects non-series indexing before using `time[rates_total - 1]` and iterating older/newer pairs.

---

### F4 — Object type and property reads are not validated

**Severity:** Low  
**Disposition:** Optional hardening  
**Primary code:** `DrawBoundary()` (lines 62–79), `DeleteExpiredBoundaryObjects()` (lines 45–57)

#### Problem

- `DrawBoundary()` uses `ObjectFind()` by name only. If a same-named object of a different type exists, the code will not create a vertical line and may simply fail to set vline properties.
- `DeleteExpiredBoundaryObjects()` reads `OBJPROP_TIME` without checking the return value. For a prefix object without a time property, `ObjectGetInteger()` can return `0`, causing the object to be treated as expired and deleted.

The prefix is supposed to be reserved for this indicator, so these are defensive concerns rather than normal-operation bugs.

#### Recommended implementation

Before creating or refreshing a line, verify that a same-named object is actually an `OBJ_VLINE`:

```mql5
   if(ObjectFind(0, name) >= 0 &&
      ObjectGetInteger(0, name, OBJPROP_TYPE) != OBJ_VLINE)
      ObjectDelete(0, name);
```

If `DeleteExpiredBoundaryObjects()` is retained after F1, guard the time read:

```mql5
   const long object_time = ObjectGetInteger(0, name, OBJPROP_TIME);
   if(object_time > 0 &&
      (datetime)object_time < lookback_start)
      ObjectDelete(0, name);
```

If F1's name-based reconciliation is implemented, the expiry function can be removed, and this property-read concern disappears.

---

### F5 — Object creation failures are silent and state is committed before drawing

**Severity:** Low  
**Disposition:** Optional hardening  
**Primary code:** `DrawBoundary()` (lines 65–69), `OnCalculate()` (lines 163–169)

#### Problem

`ObjectCreate()` failure returns silently. Because the state (`g_last_rates_total`, `g_last_bar_time`) is updated before `ScanBoundaries()` runs, a transient creation failure is not retried until the next bar. The line may be missing for the remainder of the current bar.

#### Recommended implementation

At minimum, log the failure:

```mql5
   if(!ObjectCreate(0, name, OBJ_VLINE, 0, bar_time, 0.0))
     {
      PrintFormat("%s: ObjectCreate failed for %s, error=%d",
                  __FUNCTION__, name, GetLastError());
      return;
     }
```

If stronger recovery is desired, make `DrawBoundary()`/`ScanBoundaries()` return a success flag and leave the state dirty when any object operation fails, so the next calculation retries. Avoid a design that retries on every tick for a permanently failing chart; a bounded retry or next-bar retry is sufficient for this indicator.

---

### F6 — Zero-bar path does not reconcile prefix objects

**Severity:** Low  
**Disposition:** Optional hardening  
**Primary code:** `OnCalculate()` (lines 155–159)

#### Problem

If `rates_total` drops to zero while the indicator is running, `OnCalculate()` returns before `ScanBoundaries()` and no prefix objects are removed. This is uncommon, but the chart could then retain old lines until reinitialization.

#### Recommended implementation

If the specification's “return without drawing” is interpreted as allowing cleanup, call the existing cleanup before returning:

```mql5
   if(rates_total <= 0)
     {
      DeleteAllBoundaryObjects();
      return 0;
     }
```

This is optional; the normal initialization path already cleans up when the indicator is attached to an empty chart.

---

### F7 — Multiple instances on the same chart are not supported

**Severity:** Informational  
**Disposition:** Document or leave out of scope

Object names and the cleanup prefix are shared per chart. Two copies of the indicator on one chart will create the same object names, and `OnInit()`/`OnDeinit()` in either instance can delete the other's lines. The specification does not require multi-instance support.

**Recommendation:** Document “do not attach multiple copies of this indicator to the same chart” in the README, or leave this explicitly out of scope.

---

## 4. Minor issues and nits

These are not blockers and do not require behavior changes:

1. **Lookback start is not stored in state.** §11 says the state should keep at least the bar count, newest bar time, and lookback start. The implementation derives the lookback start on each scan. This is behaviorally equivalent and acceptable.
2. **Initial scan is deferred to the first `OnCalculate()`.** This matches §11 and is idiomatic MQL5; the terminal normally calls `OnCalculate()` immediately after initialization.
3. **The scan includes one predecessor bar before the lookback boundary.** This is intentional and arguably better than skipping a boundary-crossing gap. The resulting line is still within the lookback, so acceptance criterion 9 is not affected.
4. **`DrawBoundary()` re-sets `OBJPROP_TIME` on existing lines.** The value is derived from the object name and is identical, so there is no visible repaint. If implementing strictly, set the time only when creating the object.
5. **`OBJPROP_RAY` is not explicitly set.** For a vertical line this controls display in chart subwindows. Setting `OBJPROP_RAY` to `false` makes main-window-only rendering deterministic.
6. **No `#property version` or `#property description`.** Purely cosmetic.
7. **The file has no newline at end of file.** Cosmetic; fix when editing the file.
8. **README update recommended.** After F1, add that the indicator reconciles its objects after a rescan and removes lines for gaps that were later backfilled. Also document the multiple-instance limitation if F7 is accepted.

---

## 5. Implementation plan

Recommended order:

1. **Baseline compile/test.** Compile the unmodified file in MetaEditor and record warnings/errors. This review could not do that.
2. **F3: Explicit indexing.** Add `ArraySetAsSeries(time, false)` before reading `time[rates_total - 1]`.
3. **F2: Rescan trigger.** Add `prev_calculated == 0` to the `OnCalculate()` rescan condition.
4. **F1: Reconciliation.** Add the detected-name collection and pruning pass. Remove or retain `DeleteExpiredBoundaryObjects()` as desired; the pruning pass makes it redundant.
5. **F4: Object validation.** Add the `OBJPROP_TYPE` check and guard any remaining `OBJPROP_TIME` reads.
6. **F5: Logging.** Add `PrintFormat()` for `ObjectCreate()` failures; optionally add retry semantics.
7. **F6: Zero-bar cleanup.** Add prefix cleanup in the `rates_total <= 0` branch if desired.
8. **F7: Documentation.** Update `README.md` with reconciliation behavior and the multiple-instance limitation.
9. **Compile and test.** Run the test plan in Section 7.
10. **Optional spec clarification.** Add a sentence to §9.2: “After scanning, remove any prefix object within the lookback that does not correspond to a detected rollover time.” This makes F1 explicit rather than implied by acceptance criterion 7.

### Things that must not change

- Detection formula and 45-minute excess threshold.
- 30-day lookback and lookback anchor at the newest bar.
- H2/H4 and higher no-op behavior.
- Object type, name format, prefix, color, style, width, foreground/background, selectable, and hidden settings.
- No inputs, labels, alerts, session boxes, symbol filter, exchange calendar, or timezone calculations.
- No full-history rescan on ordinary ticks.
- Cleanup scope: only objects carrying `CME_SESSION_` may be deleted.
- Object names must remain deterministic per rollover time so scans remain idempotent.

---

## 6. Suggested patch outline

This is illustrative, not a complete replacement file.

### 6.1 `OnCalculate()`

```mql5
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
  {
   if(rates_total <= 0)
      return 0;

   if(PeriodSeconds(_Period) > CME_MAX_TIMEFRAME_SECONDS)
      return rates_total;

   // Make the indexing direction explicit.
   ArraySetAsSeries(time, false);

   const datetime newest_time = time[rates_total - 1];

   if(prev_calculated == 0 ||
      g_last_rates_total == -1 ||
      rates_total != g_last_rates_total ||
      newest_time != g_last_bar_time)
     {
      g_last_rates_total = rates_total;
      g_last_bar_time    = newest_time;
      ScanBoundaries(time, rates_total);
     }

   return rates_total;
  }
```

### 6.2 `ScanBoundaries()`

```mql5
void ScanBoundaries(const datetime &time[], const int rates_total)
  {
   if(rates_total <= 0)
      return;

   const datetime newest_time    = time[rates_total - 1];
   const datetime lookback_start = (datetime)((long)newest_time - CME_LOOKBACK_SECONDS);
   const long timeframe_seconds  = (long)PeriodSeconds(_Period);

   int first = rates_total - 1;
   while(first > 0 && time[first - 1] >= lookback_start)
      --first;

   int start = first;
   if(start < 1)
      start = 1;

   string detected[];

   for(int i = start; i < rates_total; ++i)
     {
      const long gap    = (long)time[i] - (long)time[i - 1];
      const long excess = gap - timeframe_seconds;
      if(excess >= CME_GAP_MARGIN_SECONDS)
        {
         DrawBoundary(time[i]);

         const int n = ArraySize(detected);
         ArrayResize(detected, n + 1);
         detected[n] = BoundaryObjectName(time[i]);
        }
     }

   PruneBoundaryObjects(detected);
   ChartRedraw(0);
  }
```

### 6.3 Pruning helper

```mql5
bool ContainsBoundaryName(const string &names[], const string name)
  {
   for(int i = 0; i < ArraySize(names); ++i)
      if(names[i] == name)
         return true;
   return false;
  }

void PruneBoundaryObjects(const string &detected[])
  {
   for(int i = ObjectsTotal(0, -1, -1) - 1; i >= 0; --i)
     {
      const string name = ObjectName(0, i, -1, -1);
      if(StringFind(name, CME_PREFIX) != 0)
         continue;

      if(!ContainsBoundaryName(detected, name))
         ObjectDelete(0, name);
     }
  }
```

### 6.4 Object validation in `DrawBoundary()`

```mql5
void DrawBoundary(const datetime bar_time)
  {
   const string name = BoundaryObjectName(bar_time);
   bool exists = (ObjectFind(0, name) >= 0);

   if(exists &&
      ObjectGetInteger(0, name, OBJPROP_TYPE) != OBJ_VLINE)
     {
      ObjectDelete(0, name);
      exists = false;
     }

   if(!exists)
     {
      if(!ObjectCreate(0, name, OBJ_VLINE, 0, bar_time, 0.0))
        {
         PrintFormat("%s: ObjectCreate failed for %s, error=%d",
                     __FUNCTION__, name, GetLastError());
         return;
        }
     }

   ObjectSetInteger(0, name, OBJPROP_TIME, (long)bar_time);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clrBlack);
   ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTED, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, name, OBJPROP_RAY, false);
  }
```

---

## 7. Test plan

MetaEditor/MetaTrader 5 is required for compile and runtime testing. The following tests cover both the new changes and the existing acceptance criteria.

### 7.1 Compile

- Compile `CME_Session_Boundary.mq5` with MetaEditor (F7).
- Expect zero errors. Investigate warnings, especially any unused-parameter warnings.
- Confirm `indicator_buffers 0` and `indicator_plots 0` are accepted by the target build.

### 7.2 Object properties

Use an MQL5 script or the Object List to inspect every object whose name starts with `CME_SESSION_`:

- Type is `OBJ_VLINE`.
- Name matches `CME_SESSION_YYYYMMDD_HHMM`.
- Color is `clrBlack`.
- Style is `STYLE_DASH`.
- Width is 1.
- `OBJPROP_BACK` is false (foreground).
- `OBJPROP_SELECTABLE` is false.
- `OBJPROP_HIDDEN` is true.
- `OBJPROP_RAY` is false, if explicitly set.

### 7.3 MNQ M1 acceptance test

- Use an MNQ M1 chart with at least 30 days of history.
- Verify one line at 23:00 server time after each 21:59-to-23:00 gap.
- Verify five lines per week: Sunday, Monday, Tuesday, Wednesday, Thursday.
- Verify no Friday 23:00 line.
- Verify a line appears at the Sunday open after the weekend gap.
- Verify line count and positions remain stable across ordinary ticks within the same bar.

### 7.4 Other timeframes

- Repeat on M5, M15, M30, and H1.
- Verify the line timestamps are the first bar after each qualifying gap and match the M1 rollover times.
- On H2 and H4, verify the indicator draws zero `CME_SESSION_` objects and produces no errors.
- Switch M1 → M5 → H1 → H2 → H4 → M1 and verify no duplicates or leftover lines.

### 7.5 Lifecycle and cleanup

- Add an unrelated chart object (for example, a trendline with a different name) and remove the indicator.
- Verify every `CME_SESSION_` object is gone and the unrelated object remains unchanged.
- Reload the indicator and verify lines are redrawn without duplicates.
- Change the chart symbol and verify old lines are removed and new lines are drawn for the new symbol.

### 7.6 Stale-line reconciliation test

The most important new test:

1. Create a synthetic prefix object named `CME_SESSION_YYYYMMDD_HHMM` at a bar time inside the lookback that does **not** correspond to a qualifying gap. Set its time property accordingly.
2. Force a rescan without reinitializing the indicator. On M1, waiting for the next bar is sufficient; alternatively, use a controlled test chart/harness.
3. Verify the synthetic object is deleted by the pruning pass.
4. Create a synthetic object at a time that does correspond to a detected rollover and verify it remains and is refreshed, not deleted.
5. If possible, simulate a real gap backfill using an offline/custom symbol or by clearing and re-downloading history. Verify that the line for the now-filled gap disappears.

### 7.7 Rescan frequency

- Temporarily add a log message or counter at the top of `ScanBoundaries()`.
- Confirm no scan occurs on ordinary ticks within the same bar.
- Confirm a scan occurs when a new bar opens.
- Confirm a scan occurs after a history reload or backfill (`prev_calculated == 0`). Multiple scans may occur while history is delivered in chunks.
- Remove the temporary logging after the test.

### 7.8 Edge cases

- Empty history: no errors, no lines.
- One-bar history: no errors, no lines.
- Very short history: no errors; any detected gaps still produce lines.
- H2/H4: no errors, zero objects.
- Chart with an existing object whose name collides with a prefix name: verify the type-validation path replaces it with a vline.
- Remove the indicator while above H1: no errors, no leftover prefix objects.

---

## 8. Open questions

1. **`prev_calculated` with zero buffers:** MQL5 documents `prev_calculated` as the previous return value of `OnCalculate()`, so the recommended trigger should work. Confirm on the target build that it is not always zero. If it is always zero, do not add it as a trigger; keep the existing state-based guard so the indicator does not rescan on every tick.
2. **Prefix ownership:** The spec permits deletion of any object carrying the prefix. The pruning pass follows that rule. If the prefix must be treated more conservatively, restrict pruning to `OBJ_VLINE` objects; that would leave non-vline prefix objects in place, which may be inconsistent with “remove stale prefix objects” but is a narrower cleanup policy.
3. **Spec clarification:** Consider adding one sentence to §9.2 stating that non-detected prefix objects within the lookback are removed after a rescan. This makes F1 an explicit requirement rather than an inference from acceptance criterion 7.
4. **Multiple instances:** Confirm that multi-instance support is out of scope. If it is required later, use a per-instance suffix or a chart-global object registry.

---

## 9. Bottom line

The implementation is fundamentally sound and satisfies nearly all of the specification. The detection logic is correct, the H2/H4 guard is correct, and the object/lifecycle model is well implemented.

The main change before production is **object reconciliation during rescans** so that a line cannot survive after its gap is backfilled or corrected. Adding `prev_calculated == 0` as a rescan trigger and explicitly setting `ArraySetAsSeries(time, false)` are small, low-risk improvements that make the behavior more robust and self-documenting.
