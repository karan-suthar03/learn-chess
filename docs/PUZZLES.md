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
- `rating`: estimated difficulty, 400 to 2000 (see below).
- `themes`: Lichess-style tags (camelCase).
- `patterns`: the app's kebab-case pattern ids (they drive spaced review).

Ids are `g` plus six digits, unique across packs, numbered from easiest to
hardest. Files are compact JSON (no pretty printing).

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
