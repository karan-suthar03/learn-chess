# The computer opponents

All opponents run on the app's own Dart engine (`lib/engine/`), offline, on
Android and the web. `botForRating(rating)` in `lib/engine/club_bot.dart`
returns the right one.

| Name | Rating | Bot | Personality |
| --- | ---: | --- | --- |
| Pebble | 150 | GentleBot | Very gentle |
| Sprout | 300 | GentleBot | Gentle |
| Willow | 450 | GentleBot | Easy |
| Juniper | 600 | GentleBot | Steady |
| Cedar | 800 | GentleBot | Tricky |
| Maple | 1000 | ClubBot | Patient |
| Birch | 1200 | ClubBot | Sharp |
| Oak | 1400 | ClubBot | Solid |
| Pine | 1600 | ClubBot | Strong |
| Redwood | 1800 | ClubBot | Deep |
| Summit | 2000 | ClubBot | Expert |

The Play tab shows every opponent. Those at or below the learner's game
rating, plus the next two above it, can be played straight away; higher ones
are dimmed and marked "Later" (a calm note explains why, with a "Play
anyway" option).

## GentleBot (100 to 800)

Beginner play: a shallow search (1 to 3 plies), a high softmax temperature,
and beginner habits that fade with the rating ("hope chess" where it ignores
the reply, not noticing captures, sometimes leaving a piece where it can be
taken). Unchanged by this work.

## ClubBot (800 to 2000)

Each move, ClubBot:

1. plays from the small opening book while the game is still in it (the
   first few moves);
2. scores every legal move with an exact search of 2 or 3 plies, then looks
   deeper with a normal alpha-beta search whose node budget grows with the
   rating (about 2,300 nodes just above 800 up to about 130,000 at 2000). Moves the
   deep search refutes are capped at its bound, so a move that only looks
   good on the surface is not picked;
3. keeps only its few best-looking candidates (6 up to about 1150, 3 at 2000) and
   chooses among them with a softmax. The temperature falls from about 43
   centipawns just above 800 to about 4 at 2000, so a weaker bot often picks a slightly
   worse move, a stronger one almost always the best. A small "people like
   this" bonus (captures, checks, castling, developing a piece, no early
   queen or king walks) breaks near ties the way a person would;
4. sometimes has a slip (about 19% of moves just above 800, 14.5% at 1000, under 1% at 2000): it only
   looks one or two plies ahead and goes for the most natural-looking move.
   It still never walks into a mate in one. These are the mistakes people
   make (missing a quiet reply, a fork, a mating idea), not random moves.

So strength rises smoothly: deeper look, more certainty between close moves,
fewer slips. There is no "perfect, then a random blunder" pattern.

Thinking time is capped at 1.5 seconds per move (`maxThinkTime`); the search
yields to the event loop between iterations (`searchAsync`) so the web UI
keeps drawing. On a fast machine the node budget runs out first, so moves
take well under a second up to about 1600. On slow phones or in a browser
the cap can cut the top levels' search short, which makes them play a little
weaker than the table below says.

The game screen passes the earlier positions of the game to ClubBot
(`history`), so it sees repetitions as draws and doesn't shuffle back and
forth when it is winning.

## Calibration

`dart tool/calibrate_bots.dart` plays bot-vs-bot games in parallel worker
processes (one per processor by default) and fits Elo ratings by maximum
likelihood (draws count half), with bootstrap error bars. Each level plays
the two levels above it, colours alternating. Games end by mate, the usual
draw rules, or adjudication (a lead of more than 8 pawns in the static
evaluation for 8 plies in a row; at 240 plies, a 3-pawn lead wins). The
calibration runs with node limits only (no time cap), so it is reproducible.

The fit is anchored so that GentleBot 800 (Cedar) stays at 800, and ClubBot's
knobs were tuned until each named level landed near its nominal rating
relative to that anchor and to the others.

Final run (2026-12-22, 4 worker processes, 32 games per pair, 416 games;
endings: 296 adjudicated, 103 mates, 17 draws by rule or repetition):

| Level | Bot | Nominal | Fitted Elo | ± (1 sd) | Gap to previous | Avg ms/move | Max ms/move |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| g600 | GentleBot | 600 | -91 | 28 |  | 8 | 379 |
| g800 | GentleBot | 800 | 800 | 0 | 891 | 42 | 434 |
| c1000 | ClubBot | 1000 | 994 | 60 | 194 | 13 | 205 |
| c1200 | ClubBot | 1200 | 1114 | 72 | 120 | 18 | 128 |
| c1400 | ClubBot | 1400 | 1338 | 80 | 224 | 65 | 529 |
| c1600 | ClubBot | 1600 | 1458 | 90 | 121 | 100 | 649 |
| c1800 | ClubBot | 1800 | 1728 | 105 | 269 | 164 | 594 |
| c2000 | ClubBot | 2000 | 1950 | 119 | 223 | 323 | 1199 |

Pair results (points of the lower level / games):

```
g600-c1000: 0.0 / 32
c1400-c1600: 8.0 / 32
c1000-c1200: 11.5 / 32
c1200-c1600: 5.0 / 32
c1600-c2000: 2.0 / 32
c1800-c2000: 6.5 / 32
g600-g800: 0.0 / 32
c1000-c1400: 1.0 / 32
c1600-c1800: 4.0 / 32
c1200-c1400: 8.0 / 32
g800-c1200: 6.0 / 32
g800-c1000: 6.0 / 32
c1400-c1800: 4.0 / 32
```

Times are from the Dart VM on the calibration machine with four games
running at once and no time cap; the browser is slower, which is why the
app caps each move at 1.5 seconds.

ClubBot's knobs at each nominal rating (from `ClubBot` getters):

| Rating | Temperature (cp) | Slip chance | Deep nodes | Exact depth | Candidates |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1000 | 32.9 | 14.5% | 4,237 | 2 | 6 |
| 1200 | 24.1 | 10.3% | 7,919 | 2 | 5 |
| 1400 | 16.7 | 6.8% | 15,555 | 3 | 5 |
| 1600 | 10.8 | 4.0% | 31,283 | 3 | 4 |
| 1800 | 6.5 | 2.0% | 63,944 | 3 | 4 |
| 2000 | 4.2 | 0.9% | 132,333 | 3 | 3 |

Tuning history, briefly: a first version (high temperatures) made ClubBot
1000 lose every game to GentleBot 800. Lower temperatures and a candidate
cut gave a ladder close to nominal but with too much node budget at the top
(over a second per move); a smaller budget squeezed 1600 to 2000 together;
steeper top-end knobs then stretched the whole ladder about 25% and put it
some 130 points high. The last step kept those knob curves and remapped the
nominal rating onto them (a linear fit of fitted against nominal rating),
which gave the table above. 1200 and 1600 land about 90 and 140 points
under their names, within about 1.5 standard deviations; the order is right
everywhere.

### How to read these numbers

- The ratings are estimates on the app's own scale, anchored to GentleBot's
  existing 800. They are not ratings measured against people, and they are
  not FIDE, Lichess or Chess.com ratings. A real 1400 player may find Oak
  easier or harder than an even match.
- Bot-vs-bot results stretch gaps between levels that differ in blunder
  rate: GentleBot 600 scores almost nothing against GentleBot 800, so it
  fits far below 600. That spread comes from GentleBot's own design (made
  for people, where a blunder is less likely to be punished every time) and
  is left as it is. Among the ClubBot levels the fitted gaps are close to
  the nominal 200 points.
- The ± column is one standard deviation from 100 bootstrap resamples. With
  24 games per pair, neighbouring levels can swap by chance in a single run;
  the order and the overall slope are what the tuning aimed for.
- The learner's in-app rating comes from their games against these bots
  (Glicko-2 with each bot at its nominal rating), so it inherits this scale.
