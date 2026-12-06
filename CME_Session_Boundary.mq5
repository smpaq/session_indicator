//+------------------------------------------------------------------+
//|                                      CME_Session_Boundary.mq5    |
//|  Draws a vertical line at each CME trading-day rollover on        |
//|  intraday charts from M1 through H1. Detection is data-driven:   |
//|  a gap of at least 45 minutes beyond the chart timeframe marks    |
//|  the first bar after the daily maintenance halt.                  |
//|                                                                  |
//|  Full specification: docs/specs.md                                |
//+------------------------------------------------------------------+
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

#define CME_PREFIX                 "CME_SESSION_"
#define CME_LOOKBACK_SECONDS       (30 * 24 * 60 * 60)
#define CME_GAP_MARGIN_SECONDS     (45 * 60)
#define CME_MAX_TIMEFRAME_SECONDS  (60 * 60)

int      g_last_rates_total = -1;
datetime g_last_bar_time    = 0;

//+------------------------------------------------------------------+
//| Build the object name for a rollover bar open time.              |
//+------------------------------------------------------------------+
string BoundaryObjectName(const datetime bar_time)
  {
   MqlDateTime parts;
   TimeToStruct(bar_time, parts);
   return StringFormat("%s%04d%02d%02d_%02d%02d",
                       CME_PREFIX, parts.year, parts.mon, parts.day,
                       parts.hour, parts.min);
  }

//+------------------------------------------------------------------+
//| Delete every object created by this indicator.                   |
//+------------------------------------------------------------------+
void DeleteAllBoundaryObjects()
  {
   ObjectsDeleteAll(0, CME_PREFIX);
  }

//+------------------------------------------------------------------+
//| Delete indicator objects older than the lookback start.          |
//+------------------------------------------------------------------+
void DeleteExpiredBoundaryObjects(const datetime lookback_start)
  {
   for(int i = ObjectsTotal(0, -1, -1) - 1; i >= 0; --i)
     {
      string name = ObjectName(0, i, -1, -1);
      if(StringFind(name, CME_PREFIX) != 0)
         continue;

      datetime object_time = (datetime)ObjectGetInteger(0, name, OBJPROP_TIME);
      if(object_time < lookback_start)
         ObjectDelete(0, name);
     }
  }

//+------------------------------------------------------------------+
//| Create or refresh the vertical line at a rollover bar time.      |
//+------------------------------------------------------------------+
void DrawBoundary(const datetime bar_time)
  {
   string name = BoundaryObjectName(bar_time);
   if(ObjectFind(0, name) < 0)
     {
      if(!ObjectCreate(0, name, OBJ_VLINE, 0, bar_time, 0.0))
         return;
     }

   ObjectSetInteger(0, name, OBJPROP_TIME, (long)bar_time);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clrBlack);
   ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTED, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

//+------------------------------------------------------------------+
//| Scan bar pairs within the lookback and draw qualifying lines.    |
//+------------------------------------------------------------------+
void ScanBoundaries(const datetime &time[], const int rates_total)
  {
   if(rates_total <= 0)
      return;

   const datetime newest_time      = time[rates_total - 1];
   const datetime lookback_start   = (datetime)((long)newest_time - CME_LOOKBACK_SECONDS);
   const long     timeframe_seconds = (long)PeriodSeconds(_Period);

   // Find the first bar at or after the lookback start.
   int first = rates_total - 1;
   while(first > 0 && time[first - 1] >= lookback_start)
      --first;

   // Start at the second bar at the earliest. When the predecessor is just
   // before the lookback, that pair may still mark a boundary inside it.
   int start = first;
   if(start < 1)
      start = 1;

   for(int i = start; i < rates_total; ++i)
     {
      const long gap    = (long)time[i] - (long)time[i - 1];
      const long excess = gap - timeframe_seconds;
      if(excess >= CME_GAP_MARGIN_SECONDS)
         DrawBoundary(time[i]);
     }

   DeleteExpiredBoundaryObjects(lookback_start);
   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| Custom indicator initialization.                                 |
//+------------------------------------------------------------------+
int OnInit()
  {
   DeleteAllBoundaryObjects();
   g_last_rates_total = -1;
   g_last_bar_time    = 0;

   // Above H1 the maintenance halt is not visible as a bar gap, so only
   // the cleanup above runs. This is a silent no-op by design.
   if(PeriodSeconds(_Period) > CME_MAX_TIMEFRAME_SECONDS)
      return INIT_SUCCEEDED;

   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
//| Custom indicator deinitialization.                               |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   DeleteAllBoundaryObjects();
  }

//+------------------------------------------------------------------+
//| Custom indicator calculation.                                    |
//+------------------------------------------------------------------+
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

   const datetime newest_time = time[rates_total - 1];

   if(g_last_rates_total == -1 ||
      rates_total != g_last_rates_total ||
      newest_time != g_last_bar_time)
     {
      g_last_rates_total = rates_total;
      g_last_bar_time    = newest_time;
      ScanBoundaries(time, rates_total);
     }

   return rates_total;
  }
//+------------------------------------------------------------------+