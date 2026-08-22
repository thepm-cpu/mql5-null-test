//+------------------------------------------------------------------+
//|  CRT_Sweep_RANDOM.mq5                                            |
//|                                                                   |
//|  ***  THIS IS A TEST BUILD. NOT FOR TRADING.  ***                 |
//|                                                                   |
//|  Identical to CRT_Sweep_v2 except for three additions that let    |
//|  you feed the engine a known ZERO-EDGE signal and check what      |
//|  comes back out.                                                  |
//|                                                                   |
//|  WHY: every part of this file - the fill logic, the spread shift, |
//|  the zombie rule, the limit-only rule, the lot sizing - could      |
//|  invent profit on its own. Feeding it a coin flip is the only way |
//|  to find out. If a coin flip makes money, the setup was never the  |
//|  reason for the backtest result.                                  |
//|                                                                   |
//|  WHAT THE ANSWER SHOULD BE:                                       |
//|    Fair win rate at 0.30 R:R is 76.9%.                            |
//|    A clean engine returns roughly 75-78% win rate, and a total R   |
//|    slightly NEGATIVE - about equal to the cost of trading.        |
//|    Anything at or above 80% means something in here is broken.    |
//|    88% means the look-ahead bug is back.                          |
//|                                                                   |
//|  THREE MODES:                                                     |
//|    InpRandomDir = true   Keep the real setups and the real bars.  |
//|                          Flip only the buy/sell direction.        |
//|                          Tests: does the DIRECTION carry the edge? |
//|                                                                   |
//|    InpRandomBar = true   Ignore the pattern completely. Fire on   |
//|                          random bars, random direction.           |
//|                          Tests: does the SETUP matter at all?     |
//|                                                                   |
//|    Both false            Runs as the normal strategy, for a       |
//|                          like-for-like comparison.                |
//|                                                                   |
//|  RUN ORDER:                                                       |
//|    1. InpRandomDir = true, seeds 1 through 5. Note each win rate.  |
//|    2. InpRandomBar = true, seeds 1 through 5. Note each win rate.  |
//|    3. Both false. Compare against the two sets above.             |
//|                                                                   |
//|  ONE RUN IS NOT ENOUGH. A single random pass can land high or low  |
//|  by chance. Five seeds shows you the spread. With ~1900 trades the |
//|  normal wobble is about 1 percentage point, so five runs should    |
//|  all sit inside roughly 75-79%.                                   |
//+------------------------------------------------------------------+
//|                                                                   |
//|  ORIGINAL HEADER, KEPT FOR REFERENCE:                             |
//|                                                                   |
//|  Three-candle sweep-and-reclaim.                                  |
//|    Candle 1 = the range candle.                                   |
//|    Candle 2 = opens inside candle 1's extreme, trades through it, |
//|               closes back inside. This is the "sweep".            |
//|    Entry    = 0.702 retracement of candle 2 (a discount entry).   |
//|    Stop     = candle 2's swept extreme.                           |
//|    Target   = 0.30 x risk.                                        |
//|                                                                   |
//|  1. ZOMBIE INVALIDATION. If price reaches candle 2's extreme      |
//|     BEFORE the entry fills, the setup is dead - delete the order. |
//|  2. SPREAD-SHIFTED PLACEMENT. Levels come from bid-based candles. |
//|  3. LIMIT ENTRIES ONLY. Skip if price already ran to the level.   |
//|                                                                   |
//|  CLAIMED BACKTEST RESULT (this is what we are checking):           |
//|    XAUUSD 4H  1918 trades  88.6% win  +0.1096R  +210.1R  7/7 yrs  |
//|    NAS100 1H  6135 trades  89.5% win  +0.0840R  +515.6R  6/6 yrs  |
//|    NAS100 4H  1911 trades  86.9% win  +0.0790R  +150.9R  6/6 yrs  |
//+------------------------------------------------------------------+
#property copyright "CRT sweep-and-reclaim - RANDOM CHECK BUILD"
#property version   "2.00r"
#property strict

#include <Trade\Trade.mqh>
#include <Trade\SymbolInfo.mqh>

input group             "=== RANDOM CHECK (test build only) ==="
input bool              InpRandomDir       = false;     // Mode 1: real setups, coin-flip direction
input bool              InpRandomBar       = false;     // Mode 2: ignore setup, fire on random bars
input int               InpRandomBarPct    = 8;         // Mode 2 only: % of bars that fire a trade
input int               InpRandomSeed      = 1;         // Seed. Change it to get a different run. 0 = use clock.
input bool              InpBlockLiveAcct   = true;      // Refuse to start on a real-money account

input group             "=== Strategy ==="
input ENUM_TIMEFRAMES   InpTF              = PERIOD_H4;  // Signal timeframe (H4 gold, H1 or H4 NAS100)
input double            InpFib             = 0.702;      // Entry retracement of candle 2
input double            InpRR              = 0.30;       // Reward : risk
input int               InpCancelBars      = 5;          // Delete unfilled order after N bars
input int               InpMaxHoldBars     = 60;         // Force close after N bars
input bool              InpZombieRule      = true;       // Delete order if candle-2 extreme breached first
input bool              InpSpreadShift     = true;       // Shift order/SL/TP by spread
input bool              InpLimitOnly       = true;       // Take ONLY limit entries

input group             "=== Risk ==="
input double            InpRiskPct         = 0.50;       // Risk per trade, % of balance
input double            InpFixedLots       = 0.0;        // Override lots (0 = use RiskPct)
input int               InpMaxPositions    = 1;          // Max concurrent positions per symbol
input double            InpMaxSpreadPoints = 40;         // Skip new setups above this spread

input group             "=== Daily loss stop (prop challenges) ==="
input bool              InpUseDailyStop    = false;      // Halt trading after a daily loss
input double            InpDailyStopPct    = 3.0;        // Halt at this % below the day's opening equity

input group             "=== Sessions (DST handled from GMT) ==="
input bool              InpUseSessions     = true;
input int               InpLondonStart     = 8;
input int               InpLondonEnd       = 16;
input int               InpNewYorkStart    = 8;
input int               InpNewYorkEnd      = 17;

input group             "=== Misc ==="
input long              InpMagic           = 770230;
input bool              InpAllowLong       = true;
input bool              InpAllowShort      = true;
input bool              InpVerbose         = true;

CTrade      trade;
CSymbolInfo sym;
datetime    g_lastBar   = 0;
double      g_dayOpenEq = 0.0;
int         g_dayOfYear = -1;
bool        g_halted    = false;

#define MAXWATCH 32
struct Watch { ulong ticket; bool isLong; double invalidate; datetime placed; };
Watch  g_watch[MAXWATCH];
int    g_watchN = 0;

//+------------------------------------------------------------------+
//| DST helpers                                                       |
//+------------------------------------------------------------------+
datetime NthSunday(const int year,const int month,const int nth)
  {
   MqlDateTime t; ZeroMemory(t); t.year=year; t.mon=month; t.hour=0; t.min=0; t.sec=0;
   int count=0;
   for(int day=1; day<=31; day++)
     {
      t.day=day; datetime dd=StructToTime(t);
      MqlDateTime cc; TimeToStruct(dd,cc);
      if(cc.mon!=month) break;
      if(cc.day_of_week==0) { count++; if(count==nth) return dd; }
     }
   return 0;
  }
datetime LastSunday(const int year,const int month)
  {
   datetime best=0; MqlDateTime t; ZeroMemory(t);
   t.year=year; t.mon=month; t.hour=0; t.min=0; t.sec=0;
   for(int day=1; day<=31; day++)
     {
      t.day=day; datetime dd=StructToTime(t);
      MqlDateTime cc; TimeToStruct(dd,cc);
      if(cc.mon!=month) break;
      if(cc.day_of_week==0) best=dd;
     }
   return best;
  }
bool IsEuDst(const datetime gmt)
  { MqlDateTime t; TimeToStruct(gmt,t);
    return (gmt>=LastSunday(t.year,3)+3600 && gmt<LastSunday(t.year,10)+3600); }
bool IsUsDst(const datetime gmt)
  { MqlDateTime t; TimeToStruct(gmt,t);
    return (gmt>=NthSunday(t.year,3,2)+7*3600 && gmt<NthSunday(t.year,11,1)+6*3600); }

bool InSession()
  {
   if(!InpUseSessions) return true;
   datetime gmt=TimeGMT(); MqlDateTime g; TimeToStruct(gmt,g);
   if(g.day_of_week==0 || g.day_of_week==6) return false;
   MqlDateTime L; TimeToStruct(gmt+(IsEuDst(gmt)?1:0)*3600,L);
   MqlDateTime N; TimeToStruct(gmt+(IsUsDst(gmt)?-4:-5)*3600,N);
   bool inL=(L.day_of_week>=1 && L.day_of_week<=5 && L.hour>=InpLondonStart  && L.hour<InpLondonEnd);
   bool inN=(N.day_of_week>=1 && N.day_of_week<=5 && N.hour>=InpNewYorkStart && N.hour<InpNewYorkEnd);
   return (inL||inN);
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   //--- RANDOM CHECK ADDITION 1 of 3: seed the coin flip -------------
   if(InpRandomSeed>0) MathSrand(InpRandomSeed);
   else                MathSrand((int)TimeLocal());

   bool randomMode = (InpRandomDir || InpRandomBar);

   //--- safety: never let a random build touch real money ------------
   if(randomMode && InpBlockLiveAcct)
     {
      long mode=AccountInfoInteger(ACCOUNT_TRADE_MODE);
      if(mode==ACCOUNT_TRADE_MODE_REAL)
        {
         Print("BLOCKED: this is the RANDOM CHECK build and this is a live account. Not starting.");
         return INIT_FAILED;
        }
     }

   if(InpRandomDir && InpRandomBar)
     {
      Print("BLOCKED: turn on ONE random mode at a time, not both.");
      return INIT_PARAMETERS_INCORRECT;
     }

   if(!sym.Name(_Symbol)) return INIT_FAILED;
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(20);
   if(InpFib<=0.0 || InpFib>=1.0) return INIT_PARAMETERS_INCORRECT;
   if(InpRR<=0.0)                 return INIT_PARAMETERS_INCORRECT;
   if(InpRandomBarPct<1 || InpRandomBarPct>100) return INIT_PARAMETERS_INCORRECT;
   g_dayOpenEq=AccountInfoDouble(ACCOUNT_EQUITY);

   string tag = "REAL SIGNAL";
   if(InpRandomDir) tag="*** RANDOM DIRECTION - TEST ONLY ***";
   if(InpRandomBar) tag="*** RANDOM BARS + DIRECTION - TEST ONLY ***";

   PrintFormat("CRT_Sweep_RANDOM | %s | %s %s | fib %.3f | RR %.2f | risk %.2f%% | seed %d | zombie=%s | spreadShift=%s",
               tag,_Symbol,EnumToString(InpTF),InpFib,InpRR,InpRiskPct,InpRandomSeed,
               InpZombieRule?"ON":"OFF", InpSpreadShift?"ON":"OFF");

   if(randomMode)
      PrintFormat("Expected win rate on a clean engine: %.1f%% (fair odds at %.2f R:R), minus costs.",
                  100.0/(1.0+InpRR), InpRR);

   return INIT_SUCCEEDED;
  }
void OnDeinit(const int reason) {}

bool IsNewBar()
  { datetime t=iTime(_Symbol,InpTF,0);
    if(t==0) return false;
    if(t!=g_lastBar){ g_lastBar=t; return true; }
    return false; }

int CountPositions()
  { int c=0;
    for(int i=PositionsTotal()-1;i>=0;i--){ ulong tk=PositionGetTicket(i); if(tk==0) continue;
      if(PositionGetString(POSITION_SYMBOL)==_Symbol && PositionGetInteger(POSITION_MAGIC)==InpMagic) c++; }
    return c; }
int CountOrders()
  { int c=0;
    for(int i=OrdersTotal()-1;i>=0;i--){ ulong tk=OrderGetTicket(i); if(tk==0) continue;
      if(OrderGetString(ORDER_SYMBOL)==_Symbol && OrderGetInteger(ORDER_MAGIC)==InpMagic) c++; }
    return c; }

double LotsForRisk(const double stopDistance)
  {
   if(InpFixedLots>0.0) return InpFixedLots;
   if(stopDistance<=0.0) return 0.0;
   double tv=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_VALUE);
   double tsz=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   if(tv<=0.0||tsz<=0.0) return 0.0;
   double perUnit=tv/tsz;
   double riskMoney=AccountInfoDouble(ACCOUNT_BALANCE)*InpRiskPct/100.0;
   double lots=riskMoney/(stopDistance*perUnit);
   double mn=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double mx=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   double st=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP); if(st<=0.0) st=0.01;
   lots=MathFloor(lots/st)*st;
   if(lots<mn) return 0.0;
   if(lots>mx) lots=mx;
   return NormalizeDouble(lots,2);
  }

//+------------------------------------------------------------------+
//| THE ZOMBIE RULE. Runs every tick, not on bar close.               |
//+------------------------------------------------------------------+
void PoliceZombies()
  {
   if(!InpZombieRule || g_watchN==0) return;
   sym.RefreshRates();
   double bid=sym.Bid(), ask=sym.Ask();
   for(int i=g_watchN-1;i>=0;i--)
     {
      bool stillPending=false;
      for(int j=OrdersTotal()-1;j>=0;j--)
         if(OrderGetTicket(j)==g_watch[i].ticket){ stillPending=true; break; }
      if(!stillPending)
        { for(int k=i;k<g_watchN-1;k++) g_watch[k]=g_watch[k+1]; g_watchN--; continue; }

      // long  -> dead if BID trades down to candle 2's low
      // short -> dead if ASK trades up to candle 2's high
      bool dead = g_watch[i].isLong ? (bid<=g_watch[i].invalidate)
                                    : (ask>=g_watch[i].invalidate);
      if(dead)
        {
         if(trade.OrderDelete(g_watch[i].ticket) && InpVerbose)
            PrintFormat("ZOMBIE: deleted #%I64u - candle-2 extreme %.*f breached before fill",
                        g_watch[i].ticket,(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS),
                        g_watch[i].invalidate);
         for(int k=i;k<g_watchN-1;k++) g_watch[k]=g_watch[k+1];
         g_watchN--;
        }
     }
  }

void Housekeeping()
  {
   long secs=PeriodSeconds(InpTF); datetime now=TimeCurrent();
   for(int i=OrdersTotal()-1;i>=0;i--)
     {
      ulong tk=OrderGetTicket(i); if(tk==0) continue;
      if(OrderGetString(ORDER_SYMBOL)!=_Symbol || OrderGetInteger(ORDER_MAGIC)!=InpMagic) continue;
      datetime setup=(datetime)OrderGetInteger(ORDER_TIME_SETUP);
      bool old=(now-setup)>=(InpCancelBars*secs);
      bool shut=(InpUseSessions && !InSession());
      if(old||shut)
        { trade.OrderDelete(tk);
          if(InpVerbose) PrintFormat("Deleted #%I64u (%s)",tk,old?"expired":"session closed"); }
     }
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong tk=PositionGetTicket(i); if(tk==0) continue;
      if(!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol || PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      if((now-(datetime)PositionGetInteger(POSITION_TIME))>=(InpMaxHoldBars*secs))
        { trade.PositionClose(tk);
          if(InpVerbose) PrintFormat("Closed #%I64u on the %d-bar time stop",tk,InpMaxHoldBars); }
     }
  }

void UpdateDailyStop()
  {
   MqlDateTime t; TimeToStruct(TimeCurrent(),t);
   if(t.day_of_year!=g_dayOfYear)
     { g_dayOfYear=t.day_of_year; g_dayOpenEq=AccountInfoDouble(ACCOUNT_EQUITY); g_halted=false; }
   if(!InpUseDailyStop || g_halted || g_dayOpenEq<=0.0) return;
   if(AccountInfoDouble(ACCOUNT_EQUITY) <= g_dayOpenEq*(1.0-InpDailyStopPct/100.0))
     { g_halted=true;
       if(InpVerbose) PrintFormat("DAILY STOP hit (-%.1f%%). No new setups until tomorrow.",InpDailyStopPct); }
  }

//+------------------------------------------------------------------+
void CheckSetup()
  {
   double h1=iHigh(_Symbol,InpTF,2), l1=iLow(_Symbol,InpTF,2);
   double o2=iOpen(_Symbol,InpTF,1), h2=iHigh(_Symbol,InpTF,1);
   double l2=iLow (_Symbol,InpTF,1), c2=iClose(_Symbol,InpTF,1);
   if(h1==0||h2==0) return;
   double range=h2-l2; if(range<=0.0) return;

   bool buy  = InpAllowLong  && (o2>l1) && (l2<l1) && (c2>l1);
   bool sell = InpAllowShort && (o2<h1) && (h2>h1) && (c2<h1);

   //--- RANDOM CHECK ADDITION 2 of 3 --------------------------------
   //  Everything below this block is untouched. The entry price, the
   //  stop, the target, the lot size, the spread shift, the zombie
   //  rule and the limit-only rule all run exactly as they do in the
   //  real EA. Only the SIGNAL is replaced.
   if(InpRandomBar)
     {
      // Mode 2: the pattern is ignored completely.
      if((MathRand()%100) >= InpRandomBarPct) return;
      buy=(MathRand()%2==0); sell=!buy;
     }
   else
     {
      if(buy==sell) return;                    // neither, or ambiguous
      // Mode 1: real setup, real bar, real timing - random direction only.
      if(InpRandomDir) { buy=(MathRand()%2==0); sell=!buy; }
     }
   //--- end of addition 2 -------------------------------------------

   sym.RefreshRates();
   double ask=sym.Ask(), bid=sym.Bid();
   double shift = InpSpreadShift ? (ask-bid) : 0.0;
   int digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);

   double entry,stopPx,target,invalidate,R;
   if(buy)
     {
      entry      = h2 - InpFib*range + shift;   // buy fills at ASK -> sit one spread higher
      stopPx     = l2;                          // long SL triggers on BID -> no shift
      R          = entry - stopPx; if(R<=0) return;
      target     = entry + InpRR*R;
      invalidate = l2;
     }
   else
     {
      entry      = l2 + InpFib*range;           // sell fills at BID -> no shift
      stopPx     = h2 + shift;                  // short SL triggers on ASK -> shift up
      R          = stopPx - entry; if(R<=0) return;
      target     = entry - InpRR*R + shift;     // short TP triggers on ASK -> shift up
      invalidate = h2;
     }

   double lots=LotsForRisk(MathAbs(entry-stopPx));
   if(lots<=0.0){ if(InpVerbose) Print("Skip: lot size below broker minimum"); return; }

   entry =NormalizeDouble(entry ,digits);
   stopPx=NormalizeDouble(stopPx,digits);
   target=NormalizeDouble(target,digits);

   double minDist=SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*_Point;
   bool ok=false;

   // LIMIT-ONLY RULE.
   if(buy)
     {
      if(entry >= ask-minDist)
        { if(InpLimitOnly)
            { if(InpVerbose) Print("Skip: price already at/through the level - would be a stop entry, not a retracement");
              return; }
          if(entry > ask+minDist) ok=trade.BuyStop(lots,entry,_Symbol,stopPx,target,ORDER_TIME_GTC,0,"CRT");
          else { if(InpVerbose) Print("Skip: entry inside broker minimum distance"); return; } }
      else ok=trade.BuyLimit(lots,entry,_Symbol,stopPx,target,ORDER_TIME_GTC,0,"CRT");
     }
   else
     {
      if(entry <= bid+minDist)
        { if(InpLimitOnly)
            { if(InpVerbose) Print("Skip: price already at/through the level - would be a stop entry, not a retracement");
              return; }
          if(entry < bid-minDist) ok=trade.SellStop(lots,entry,_Symbol,stopPx,target,ORDER_TIME_GTC,0,"CRT");
          else { if(InpVerbose) Print("Skip: entry inside broker minimum distance"); return; } }
      else ok=trade.SellLimit(lots,entry,_Symbol,stopPx,target,ORDER_TIME_GTC,0,"CRT");
     }

   if(ok && InpZombieRule && g_watchN<MAXWATCH)
     {
      g_watch[g_watchN].ticket    =trade.ResultOrder();
      g_watch[g_watchN].isLong    =buy;
      g_watch[g_watchN].invalidate=invalidate;
      g_watch[g_watchN].placed    =TimeCurrent();
      g_watchN++;
     }
   if(InpVerbose)
      PrintFormat("%s | entry %.*f  SL %.*f  TP %.*f | %.2f lots | invalidate %.*f | %s",
                  buy?"BUY":"SELL",digits,entry,digits,stopPx,digits,target,lots,
                  digits,invalidate, ok?"placed":"FAILED "+IntegerToString(trade.ResultRetcode()));
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   PoliceZombies();          // every tick - this is the point of it
   UpdateDailyStop();
   Housekeeping();

   if(!IsNewBar()) return;
   if(g_halted)     return;
   if(!InSession()) return;

   sym.RefreshRates();
   if((sym.Ask()-sym.Bid())/_Point > InpMaxSpreadPoints)
     { if(InpVerbose) Print("Skip: spread above limit"); return; }

   if(CountPositions()>=InpMaxPositions) return;
   if(CountOrders()   >=InpMaxPositions) return;

   CheckSetup();
  }
//+------------------------------------------------------------------+
//|  RANDOM CHECK ADDITION 3 of 3 - nothing to change here.           |
//|  Recorded so you can see the full list of edits from the original:|
//|                                                                   |
//|   1. New input group at the top (RandomDir, RandomBar, Seed etc). |
//|   2. MathSrand + safety checks at the start of OnInit().          |
//|   3. The signal-replacement block in CheckSetup().                |
//|                                                                   |
//|  Every other line is byte-identical to CRT_Sweep_v2.mq5.          |
//+------------------------------------------------------------------+
