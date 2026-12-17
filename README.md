# MQL5 Null Test — an Expert Advisor wired to a coin flip

Most EAs on GitHub are somebody's strategy. This one is a strategy **deliberately
broken**, so you can find out whether the backtest was ever measuring the strategy
at all.

---

## The short version

A Python backtest told me a three-candle sweep-and-reclaim system made **88.6% win
rate and +210R** over seven years on gold. Profitable in every one of those years.

Before trading it, I took the Expert Advisor, left every line intact — the fill
logic, the spread shift, the order cancellation rule, the lot sizing — and
replaced **only the buy/sell decision with a coin flip.** Then ran that through
MetaTrader 5's Strategy Tester five times.

At a 0.30 reward-to-risk ratio, a coin flip should win 76.9% of the time. That's
just geometry: you win a small amount often and lose a large amount rarely.

The coin flip came back at **77.24%.** The engine was clean. It wasn't inventing
anything.

Then I ran the real strategy through the same tester. **76.76%.** *Below* the coin
flip.

So the +210R wasn't coming from the market, and it wasn't coming from the EA. By
elimination it had to be in the Python engine — and it was. Details in
[What it found](#what-it-found).

---

## The results

Five seeds, coin-flip direction, XAUUSD H4, January 2024 to August 2026:

| Seed | Trades | Win rate | Net |
| --- | --- | --- | --- |
| 1 | 430 | 78.14% | +915 |
| 2 | 432 | 74.07% | −4,609 |
| 3 | 453 | 78.81% | +1,925 |
| 4 | 423 | 79.43% | +3,013 |
| 5 | 433 | 75.75% | −2,256 |
| **Average** | | **77.24%** | **−202** |

Fair value at 0.30 R:R is **76.92%**. The coin flip landed 0.32 points away from
it, and average net was slightly negative — which is exactly what a coin flip
paying spread and commission should produce.

**Then the real strategy: 76.76%, below the coin-flip average and well inside the
noise band. The setup added nothing.**

### Read the win rate. Ignore the profit.

Look at that Net column. Identical coin flips swung from −4,609 to +3,013. A 7,600
spread produced by nothing whatsoever. If a strategy run shows +3,000, that number
carries no information on its own.

This is the single most useful thing the table demonstrates, and it's why one run
is never enough. With ~430 trades the normal wobble is about 2 percentage points,
so anything up to roughly 81% could still be luck. Five seeds shows you the band.
One seed shows you a number you'll misread.

---

## How it works

Three additions to the original EA, and nothing else changed:

1. A new input group — `InpRandomDir`, `InpRandomBar`, `InpRandomSeed`
2. `MathSrand()` plus safety checks in `OnInit()`
3. A signal-replacement block inside `CheckSetup()`

Every other line is byte-identical to the live version. That matters — if the test
build differs from the real build anywhere else, you're testing the wrong program.

| Mode | What it does | Question it answers |
| --- | --- | --- |
| `InpRandomDir = true` | Real setups, real bars, real timing. Coin-flip direction only. | Does the **direction** carry the edge? |
| `InpRandomBar = true` | Ignores the pattern entirely. Fires on random bars, random direction. | Does the **setup** matter at all? |
| Both `false` | Normal strategy, for a like-for-like comparison. | — |

The EA also refuses to start in a random mode on a live account. A test build with
randomised direction should never be able to reach real money by accident.

---

## How to run it

1. Compile in MetaEditor (F4 from MT5, then F7).
2. Ctrl+R for the Strategy Tester.
3. Modelling: **every tick based on real ticks.** Anything less fakes the fills.
4. `InpRandomDir = true`, seeds 1 through 5. Record each win rate.
5. Set both modes false. Run the real strategy on the same data, same fills.
6. Compare the win rates. **Never compare the profits.**

The expected fair value is `100 / (1 + R:R)` — printed to the log on startup so
you can't forget what you're comparing against.

**Verdict:**

- Real run lands inside the random band → the setup adds nothing.
- Comfortably above it → something worth chasing.
- **At or above 80%** at 0.30 R:R → something in the engine is broken.
- **88%** → the look-ahead bug is back.

---

## What it found

The coin flip passing was the useful result, because it ruled out the EA. That
left the Python backtest, and the bug was there.

The exit scan was reading the **fill minute itself** for targets. But the order
cancellation rule had already removed every trade where price reached the stop
before filling — so a stop-out inside the fill minute was structurally impossible,
while a target hit inside that minute was not.

A one-sided filter. That minute could only ever add wins.

It applied to **42% of gold trades and 65% of NAS100 trades**, and every single one
was scored a winner.

Corrected:

| | Before | After |
| --- | --- | --- |
| XAUUSD 4H | +210R | **+116R** |
| NAS100 1H | +515R | **−565R** |

The header of the `.mq5` still carries the original 88.6% / +210R claim, kept
deliberately as the thing being checked.

---

## Honest limitations

**Mode 2 is untested.** The random-bar mode is implemented and documented, but I
have not run it. The results above are Mode 1 only — real setups with coin-flip
direction. Mode 2 asks a different and arguably harder question (does the pattern
matter at all?) and that question is still open.

**The tick data isn't as real as the setting suggests.** Pepperstone's genuine tick
history only begins in late July 2026, so despite selecting "every tick based on
real ticks", the tester was generating ticks for nearly the whole test window.
Fill realism is therefore not established by these runs.

**There's an unexplained long/short asymmetry.** Shorts won around 79.5% against
longs at around 75% — and this appears **in the coin-flip runs**, where no
directional effect should exist. It traces to the spread-shift arithmetic being
applied asymmetrically between the buy and sell branches, not to a market effect.
It is not fixed in this build.

**The defaults are not recommendations.** `InpLimitOnly` defaults to `true`. Later
testing dropped that rule, because stop-order entries turned out positive on gold
once the exit-scan bug was corrected. Treat every input as a toggle for
reproducing results, not as a settings file.

**Single instrument, single period.** Gold H4, two and a half years.

---

## Not for trading

This is a test build. In a random mode it takes deliberately meaningless trades.
The live-account block is a safety net, not a licence to be careless with it.

---

## Related

The same discipline in Python, applied to a different strategy:
[orb-backtest-engine](https://github.com/thepm-cpu/orb-backtest-engine) — a backtest engine with a
random-walk validation harness that proves it isn't manufacturing wins.

---

## Work with me

I build and validate backtests, code strategies into MetaTrader Expert Advisors,
and clean up market data pipelines. If you have a system you want tested honestly
— including being told when it's dead — get in touch.

**Email:** ossaichibuzoralex@gmail.com

---

## Licence

MIT.
