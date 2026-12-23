# Tactics puzzles

The app ships its own tactics puzzles in `assets/puzzles/`. They are made
offline by `tool/gen_puzzles.dart` with the app's own engine, in the same
spirit as the open-source lichess-puzzler (which finds puzzles in real
games). Code that uses them: `lib/puzzles/puzzle.dart` (`Puzzle`,
`PuzzleBank`) and `lib/puzzles/puzzle_themes.dart` (themes, pattern ids,
rating formula).

## Format

`assets/puzzles/index.json`

```json
{"packs":[{"id":"gen-1","file":"gen_1.json","count":2000}, ...]}
```

Each pack file:

```json
{"puzzles":[{"id":"g000001","fen":"<FEN>","moves":["e2e4","..."],
  "rating":850,"themes":["fork","knightFork","middlegame"],
  "patterns":["knight-fork"]}]}
```

- `fen`: the start position with the **solver to move**.
- `moves`: UCI moves alternating solver, opponent, solver, ... The last move
  is always the solver's, so the list has odd length. The app plays the
  opponent's moves itself.
- `rating`: estimated difficulty, 400 to 2000 in the first packs (gen_1 to
  gen_5) and 400 to 2400 in the hard packs (gen_6 and later); see below.
- `themes`: Lichess-style tags (camelCase).
- `patterns`: the app's kebab-case pattern ids (they drive spaced review).

Ids are `g` plus six digits, unique across packs. Within the first packs
(g000001 to g009604) they run from easiest to hardest; the hard packs
continue the numbering from g009605, again from easiest to hardest, so the
first packs never change. Files are compact JSON (no pretty printing).

`Puzzle.accepts(index, move)` takes the expected move, or any checkmating
move when the expected move checkmates.

## How puzzles are generated

1. **Games.** Several isolates play games between engine bots of mixed
   strength: `GentleBot` at ratings 150 to 800, and noisy fixed-depth search
   players (depth 1 to 3 with softmax noise). The noisy searchers are sound
   at short range and blind to deeper tactics, which gives harder puzzles;
   the gentle bots give the simple ones. Openings vary: up to 8 plies from
   the opening book (`bookMoves`), then up to 3 random natural moves.
2. **Candidates.** After every move a quick depth-3 search scores the
   position. A position is a candidate when the side to move (the solver)
   now has a mate in 3 or less that it did not have before, or is now at
   least +250 while it was at most +150 before the opponent's move.
3. **Depth-4 check.** A depth-4 search with exact scores for every root
   move must already show a clear best move: one that mates at once, or a
   mate no other move has, or a win (>= +200) at least 150 centipawns better
   than any other move. (The pack test repeats exactly this search.)
4. **The line.** At every solver turn a depth-5 search with exact root
   scores must find exactly one good move:
   - mate in 1: any mating move is fine (the app accepts all of them);
   - a longer mate: no other move may also force mate;
   - otherwise the best move must win (>= +200) and every other move must be
     at least 200 centipawns and 0.3 "win chance" worse (win chance =
     2 / (1 + e^(-0.00368 cp)) - 1, as Lichess uses).
   The opponent replies with the engine's best defence (depth 5). A mate
   line stops at mate (mate in 1 to 3). Any other line stops as soon as the
   solver has really won at least 2 pawns of material compared with the
   position before the opponent's mistake, after subtracting whatever the
   opponent can win straight back; it is dropped if that takes more than 4
   solver moves or a solver move stops being unique.
5. **Rejections.** A one-move "puzzle" that just takes back the piece the
   opponent took is dropped. A non-mate line is dropped if any solver
   position in it has a mate in 1. A depth-6 search must agree on the first
   move and still see a win.
6. **Merge.** Raw finds are kept as JSON lines in `.dart_tool/puzzlegen/`.
   The merge step deduplicates by position (board, side, castling, en
   passant), recomputes themes, patterns and ratings, sorts by rating, and
   writes the packs.

## Hard mode (gen_6 and later)

`--hard` keeps the same pipeline but aims at puzzles for stages 4 to 7
(about 1400 to 2400). Everything that differs:

1. **Players.** ClubBot (`lib/engine/club_bot.dart`) at 1200 to 1800 with
   node limits only, depth-2 softmax searchers, and depth 3-4 searchers
   that now and then play a depth-2 softmax pick. They see at least two
   plies, so the mistakes they leave need 3 to 6 plies to punish. The
   per-move swing search is depth 4 instead of 3.
2. **Candidates.** As before, plus a blunder that turns a small edge into
   a big one (now >= +250, before <= +400, and at least 250 better).
   Mates up to 5 moves count.
3. **Cheap filters.** Depth-4 and depth-5 exact searches must see a win
   (+150, then +200 with a 100 margin); mate in one is skipped.
4. **The line.** Every solver move must be the only good move at
   **depth 6** with exact root scores (same rules as step 4 above); the
   opponent's replies come from a depth-6 search. Lines run up to **5
   solver moves**, mates up to 5, and a winning line may end in mate.
5. **Too easy.** A provisional rating below 900 drops the line before the
   last check.
6. **Depth 7.** A depth-7 search (2.5M nodes; when the budget stops it
   earlier, the deepest finished depth) must play the same first move and
   still see a win.
7. **Defensive puzzles ("only move").** When the game is about level (the
   solver between -150 and +150) and the opponent's move made a threat (if
   the solver passed, the opponent would gain 400 or more; or a check),
   the position becomes a one-move defensive puzzle if, at depth 6 with
   exact scores, one move holds (score -150 to +199) and every other move
   is at least 250 centipawns and 0.3 win chance worse. A depth-4 filter
   comes first, taking back on the square just taken and captures that
   simply win material are skipped, a move that a depth-1 search already
   finds is too easy, and depth 7 must agree.
8. **Raw records** also keep the position and move before the puzzle
   (`prev`, `last`, for the zwischenzug detector), `mode: "hard"` and
   `defensive`.
9. **Merge.** `--append-after 5` keeps packs 1 to 5 byte for byte, skips
   their positions, and writes the new packs as gen_6, gen_7, ... with ids
   continuing after the last kept id. `--min-rating R` keeps only puzzles
   rated R or more, except that puzzles with one of the thin patterns
   (pin, skewer, double-attack, remove-defender, double-check, deflection,
   decoy, clearance, interference, zwischenzug) are kept down to R - 300.

The pack test checks a fixed sample of 8 hard puzzles with the same
depth-6 search the generator used for their first move.

## Themes and patterns

| theme | pattern | detector |
| --- | --- | --- |
| `mateIn1`, `mateIn2`, `mateIn3` | `mate-in-one`, `mate-in-two` | line ends in mate after N solver moves |
| `backRankMate` | `back-rank-mate` | `isBackRankMate` on the mating move |
| `hangingPiece` | `hanging-piece` | one move that takes an undefended (or simply lost) piece |
| `fork` | `double-attack` | a solver move attacks two worthwhile targets (`forkFrom`) and the same piece takes one next move |
| `knightFork` | `knight-fork` | a fork by a knight (filed under knight-fork only) |
| `pin` | `pin` | a solver move pins a piece and then takes it, or takes a piece that stayed pinned, or one whose only defenders are pinned to their king |
| `skewer` | `skewer` | a slider attacks a valuable piece in front of another (`lineTacticsFrom`) and then takes the one behind |
| `discoveredAttack` | `discovered-attack` | a solver piece moves off a line and uncovers a check, or an attack the slider then cashes in |
| `doubleCheck` | `double-check` | a solver move gives check with two pieces |
| `capturingDefender` | `remove-defender` | the solver takes a piece that guarded another one, then takes that one, now unguarded (a pawn only with mate) |
| `promotion` | `promotion` | a solver move promotes |
| `mate`, `advantage`, `oneMove`, `opening`, `middlegame`, `endgame` | (none) | general tags; endgame = at most 6 pieces other than kings and pawns, opening = move 12 or earlier |

Extra themes, hard packs only (`detectExtraThemes`):

| theme | pattern | detector |
| --- | --- | --- |
| `defensiveMove` | `defend-threat` | the generator's "only move to hold" puzzles (they drop `advantage` and `oneMove`) |
| `quietMove` | `quiet-move` | the first move is no capture, check or promotion (not for defensive puzzles) |
| `deflection` | `deflection` | a capture or check makes an opponent piece (not the king) leave; the next solver move lands on a square it guarded and no longer guards, and wins a piece, mates or promotes |
| `attraction` | `decoy` | the solver offers a piece (worth at least 1.5 pawns more than what it takes, or losing by static exchange), the king, queen or rook takes it, and the next solver move mates, checks on the way to winning material, or wins the lured piece |
| `clearance` | `clearance` | a solver piece leaves a square; the next solver move, by another piece, lands on or passes through it (a move it could not make before) and wins a piece, mates, promotes or checks |
| `interference` | `interference` | a solver move blocks an opponent slider's line to a square; the next solver move lands there, no longer guarded by that slider, and wins a piece, mates or promotes |
| `intermezzo` | `zwischenzug` | the opponent has just captured; instead of taking back at once (possible), the solver first captures or checks elsewhere and takes back on that square later in the line |
| `sacrifice`, `long` (3 solver moves), `veryLong` (4 or more), `mateIn4`, `mateIn5` | (none) | tags |

In the hard packs the fork, pin, skewer and capturing-defender rules are
also wider: the payoff (taking a fork target, the pinned piece, the piece
behind the skewered one, or the piece whose defender was taken) may come at
any later solver move instead of the very next one.

## Rating formula

`estimateRating` in `lib/puzzles/puzzle_themes.dart`, clamped to 400..2000:

```
500
+ mate puzzle: 300 per extra move to mate (mate in 1 adds nothing)
  otherwise:   50 + 260 per extra solver move
+ 70 per search depth beyond 1 that the engine needs before it plays the
  first move with a winning score (depths 1..5 tried, 6 if none)
+ first move quiet (no capture, no check): 250; check without capture: 60
+ first move is a sacrifice (static exchange loses 2 pawns or more): 200
+ 10 per other check or capture the solver could be tempted by (max 100)
+ 4 per piece on the board beyond 10 (max 80)
- 120 for a one-move capture of a piece left for free (hangingPiece)
```

The hard packs use the same formula, clamped to 400..2400
(`extendedMaxRating`), with two more terms (zero for the first packs) and
depth 7 as the "not found" depth (depths 1..6 tried):

```
+ 60 per solver move after the first that neither captures nor checks
+ 150 for a defensive ("only move") puzzle
```

Every term is non-negative except the free-capture discount, so a longer,
quieter, deeper line never rates lower. Roughly: a 3-move line with a
quiet first move found at depth 5 lands near 1700, a quiet sacrifice
needing depth 6 over 3 to 4 moves near 2000 to 2300, and 5-move lines at
the 2400 cap.

Longer, quieter, deeper and busier puzzles rate higher; it is a heuristic
estimate, not a measured rating. It is meant to be passed as the puzzle's
rating to `recordPuzzle` in `lib/progress/progress.dart`.

## Regenerating

```sh
dart run tool/gen_puzzles.dart --count 4000 --seed 3 --out assets/puzzles
```

Options: `--workers N` (isolates, default: number of processors),
`--minutes M` (stop after M minutes), `--raw DIR` (raw finds, default
`.dart_tool/puzzlegen`; earlier finds there are merged too), `--fresh`
(clear the raw directory first), `--merge-only` (just rebuild the packs from
the raw finds, for example after changing a theme detector or the rating
formula), `--pack-size N` (default 2000). For long runs it is faster to
compile first: `dart compile exe tool/gen_puzzles.dart -o /tmp/gen`.
Results are not bit-for-bit reproducible (the gentle bots use a time
limit). Then run `flutter test test/puzzles/`.

The hard pack gen_6 was made like this (2 isolates at low priority on a
shared 4-core machine, seeds 101 to 103 in three runs of about 2 hours 50
minutes in all; the generator was tuned between runs):

```sh
dart compile exe tool/gen_puzzles.dart -o /tmp/gen
nice -n 15 /tmp/gen --hard --workers 2 --count 20000 --minutes 128 \
  --seed 103 --raw .dart_tool/puzzlegen_hard --out /tmp/out --append-after 5
/tmp/gen --merge-only --raw .dart_tool/puzzlegen_hard --out assets/puzzles \
  --append-after 5 --min-rating 1000
```

Result: 591 raw finds, 540 kept (g009605 to g010144, 115 KB). Ratings:
13 at 800-999 (thin patterns only), 215 at 1000-1199, 218 at 1200-1399,
49 at 1400-1599, 39 at 1600-1799, 6 at 1800-2100. 212 lines have 3 or
more solver moves. Patterns: quiet-move 186, mate-in-two 129,
back-rank-mate 67, clearance 60, defend-threat 50, decoy 44, pin 34,
discovered-attack 29, promotion 19, double-attack 14, skewer 13,
double-check 11, deflection 10, knight-fork 6, zwischenzug 5,
remove-defender 3. Hard puzzles are rare and the depth-6 checks are slow
(about 4 finds a minute on two busy cores), so more packs need more CPU
time: run the same command again with a new seed and merge.

Use a separate `--raw` directory for hard runs, so a merge does not mix in
the standard finds, and always pass `--append-after 5` so the first packs
stay as they are. `--merge-only` with the same `--raw`, `--append-after`
and `--min-rating` rebuilds just the hard packs.

## Adding the Lichess puzzle database later

The Lichess puzzle database (CC0) can replace or extend these packs in the
same format. Its CSV columns are
`PuzzleId,FEN,Moves,Rating,RatingDeviation,Popularity,NbPlays,Themes,GameUrl,OpeningTags`.
In Lichess the FEN is the position **before the opponent's move**, and the
first move in `Moves` is that opponent move. So for each row:

1. play the first move of `Moves` on `FEN`; the resulting FEN is our `fen`
   (solver to move);
2. our `moves` are the remaining moves of `Moves` (already UCI, already
   ending with the solver's move);
3. `rating` = `Rating` (clamp or filter to the range the app uses);
4. `themes` = `Themes` split on spaces (same camelCase names, e.g. `fork`,
   `knightFork`, `mateIn2`, `backRankMate`, `capturingDefender`);
5. `patterns` = `patternsForThemes(themes)`;
6. `id` = for example `l` + `PuzzleId`, so it cannot clash with `g` ids.

Write them as extra pack files and list them in `index.json`. Mind the
asset size: the full database has millions of rows, so pick a subset (for
example by popularity and rating band).
