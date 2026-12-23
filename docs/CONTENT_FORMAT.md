# Course content format

All lessons are JSON files under `assets/course/`. `assets/course/index.json`
lists the stages and, for each stage, its unit files in order. Every file is
checked by `test/content_test.dart`: run `flutter test test/content_test.dart`
after any change.

## Writing style

The app must never overwhelm a beginner.

- One idea per lesson. A lesson has 4-8 exercises and takes 2-5 minutes.
- Prompts: one short sentence, at most 110 characters. Say what to do.
- `explain` (shown after a correct answer): one or two short sentences, at
  most 220 characters. Say *why*, in plain words. No chess jargon before it
  has been taught; when a new word appears, explain it once.
- Hints are questions or nudges, never the answer: "Which piece can reach the
  back row?", not "Play Ra8".
- Warm, calm, encouraging tone. No exclamation-mark spam (at most one per
  lesson). No "Great job!" filler.
- Start each lesson guided (show, then an easy task), end it open (the
  learner finds the idea alone).
- Use mini-boards (`view`) for early movement lessons, full boards once the
  learner plays real positions.

## Files

```json
// assets/course/stage1/u02_rook.json
{
  "id": "u02",
  "title": "The rook",
  "subtitle": "Straight lines, any distance",
  "icon": "r",
  "lessons": [ { ...lesson... } ]
}
```

Lesson:

```json
{
  "id": "u02-l1",               // unique; unit id + "-l" + number
  "title": "How the rook moves",
  "goal": "Move a rook along rows and columns.",   // one sentence
  "intro": "The rook moves in straight lines...",  // optional, <= 220 chars
  "checkpoint": false,          // true for the stage test lesson only
  "exercises": [ ... ]
}
```

## Exercise types

Every exercise has `id` (unique: lesson id + "-e" + number), `type`,
`prompt`, and usually `fen`. Optional on all: `view`, `orientation`
(`white`/`black`, default = side to move), `hints` (list of 1-3 nudges),
`explain`, `pattern`, `highlights`, `arrows`.

- `view`: mini-board window, two corner squares, e.g. `"a1-e5"`. Every piece
  that matters must be inside the window.
- `highlights`: `[{"square":"e4","kind":"focus"}]`; kinds `good`, `bad`,
  `focus`, `hint`.
- `arrows`: `[["e2","e4"], ["g1","f3","good"]]`.
- `pattern`: kebab-case id of the idea practised (e.g. `rook-moves`,
  `knight-fork`, `back-rank-mate`). Exercises with the same pattern are
  reused in spaced review, so give every task exercise a pattern and keep
  the same id across lessons for the same idea.
- `wrong`: `{"d1d7": "That square is guarded by the bishop."}` explains a
  specific wrong move.
- `helper`: `{"fen": "...", "view": "a1-c3", "text": "..."}` a tiny
  simpler position shown as the second hint (CT-ART style).

### show

A card that explains something with a board. No task; the learner taps Next.

```json
{"id":"u02-l1-e1","type":"show","fen":"8/8/8/8/3R4/8/8/8 w - - 0 1",
 "view":"a1-h8","prompt":"The rook moves along rows and columns, as far as it likes.",
 "arrows":[["d4","d8"],["d4","h4"],["d4","d1"],["d4","a4"]]}
```

### collect

The side to move has one piece (or name it with `movable`). The learner moves
it to land on every star. Enemy pieces never move; landing on a square an
enemy piece attacks fails the exercise. `par` = the fewest moves needed (the
test computes the true minimum and requires `par` to equal it).

```json
{"id":"u02-l1-e2","type":"collect","fen":"8/8/8/8/8/8/8/R7 w - - 0 1",
 "view":"a1-d4","stars":["a4","d4"],"par":2,
 "prompt":"Collect both stars with the rook.","pattern":"rook-moves"}
```

### capture

The learner's pieces capture every enemy piece. Enemy pieces never move.
Ending a move on a square attacked by an enemy piece fails the exercise.
`par` = fewest moves (checked by the test). Don't put kings in capture
exercises.

### findMove

A real position. The learner plays the right move.

- `solutions`: list of accepted UCI moves (e.g. `"e2e4"`, promotion
  `"e7e8q"`).
- `goal`: optional `"mate"` (any checkmating move is accepted),
  `"capture"`, `"check"`, `"castle"`, `"promote"`, `"escape"` (get out of
  check). With a goal, every move that meets it is also accepted.
- `line`: optional multi-move solution in UCI: learner, reply, learner, ...
  The replies are played automatically. Use `line` instead of `solutions`.

- `lineAccept`: optional, with `line` only. Extra accepted UCI moves per
  learner step, keyed by step index (0 = the learner's first move, 1 = the
  second, ...). Use it when another move works just as well *and the line
  continues the same way*: the replies stay the line's replies. On the last
  step with `"goal":"mate"` any mate is already accepted.

```json
{"id":"u40-l2-e3","type":"findMove","fen":"7k/4P1pp/8/8/8/8/5r2/K7 w - - 0 1",
 "prompt":"White to move. Mate in two.","goal":"mate",
 "line":["e7e8q","f2f8","e8f8"],
 "lineAccept":{"0":["e7e8r"]},
 "pattern":"calculation-mate-in-two"}
```

The test checks that every solution is legal, that `goal` moves do what they
say, and that `"mate"` solutions are checkmate. For `lineAccept` it checks
that each extra move is legal at its step, that the rest of the line is
still legal after it, and that on the last step of a mate line it mates.

Use positions with both kings unless it is an early movement lesson.

### quiz

```json
{"id":"u10-l3-e4","type":"quiz","fen":"7k/5Q2/6K1/8/8/8/8/8 b - - 0 1",
 "prompt":"Black to move.","question":"Is this checkmate or stalemate?",
 "choices":["Checkmate","Stalemate","Neither"],"answer":1,
 "explain":"Black is not in check but has no legal move, so it's a draw.",
 "pattern":"stalemate"}
```

`fen` is optional for quizzes. 2-4 choices; `answer` is the 0-based index.

### tapSquare

The learner taps a square. `squares` lists the correct squares; with
`"goal":"all"` they must tap every one of them. Use an empty board
(`"8/8/8/8/8/8/8/8 w - - 0 1"`) for coordinate drills.

### playout

The learner plays a position against the computer until `goal` is reached:
`"mate"` (checkmate the opponent), `"promote"` (make a queen that can't
simply be taken back, or checkmate), `"win"` (capture all enemy pieces
except the king, or checkmate), or `"draw"` (defend and hold the draw). `maxMoves` = learner moves allowed (be generous: 2x a good
player's count). The computer defends as well as it can. Both kings must be
present.

With `"draw"` the roles turn round: the learner defends and the computer
plays to win, searching deeply and choosing moves that give the learner
chances to go wrong. The learner succeeds on stalemate, too little material
to mate (e.g. the pawn is taken and only kings remain), a position repeated
three times, or by surviving `maxMoves` learner moves. They fail if they
are checkmated, or if after one of their moves the computer is further
ahead in material than at the start (it promoted, or won something that was
not won back). Set `maxMoves` long enough that a learner who goes wrong
really loses within it (about 20 for king and pawn against king). The start
position must be a true draw with correct defence (`lib/lessons/rules.dart`,
`drawGoalResult`).

### guessMove

"Guess the move" through a real game. The learner plays one side; the other
side's moves play automatically. For each of the learner's moves:

- the game move (or a move in `accept`) earns a full point;
- any other move is compared with the game move by a quick engine search
  (depth 4, small node limit). Within 50 centipawns it earns half a point.
  Either way the board then shows the game move with an arrow and "The game
  continued Nf3.", and the learner taps Next move;
- "Which piece?" limits that move to half a point, "Show me" to none.

At the end: "You matched 7 of 10 moves", with stars from the points (3 at 80%
or more, 2 at 50%, else 1).

Fields:

- `fen`: the position the game starts from (often the normal start).
- `game`: the game's moves in UCI, from `fen`, both sides.
- `side`: `"white"` or `"black"`, the side the learner guesses. The board
  shows this side at the bottom.
- `notes`: optional, ply index (0 = first move of `game`) -> one sentence
  (at most 160 characters) shown after that move: in the feedback after a
  learner move, in the coach's bubble after an opponent move. Write them
  yourself; say what the move is for.
- `accept`: optional, ply index -> extra UCI moves that count as a full match
  (only on the learner's plies). Use it for moves that are just as good and
  keep the same idea; the game still continues with its own move.
- `hints` are not used (the hint ladder is "Which piece?" then "Show me").

```json
{"id":"u52-l1-e2","type":"guessMove",
 "fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
 "prompt":"You are White. Guess each White move of this opening.",
 "side":"white",
 "game":["e2e4","e7e5","g1f3","b8c6","f1c4","f8c5","c2c3","g8f6"],
 "notes":{"4":"The bishop aims at f7, the softest square near Black's king.",
          "6":"This quiet pawn move prepares d4 to build a big centre."},
 "accept":{"6":["d2d3","e1g1"]},
 "explain":"Guessing the moves of good games trains you to look for the purpose behind every move.",
 "pattern":"guess-the-move"}
```

Game moves are facts: if you name the players, every move must be the real
one. Otherwise present it as an unnamed game. Keep games to 8-30 plies so a
lesson stays short. guessMove exercises are left out of quick warm-up
reviews and re-asks.

The test checks that every game move is legal in order, that the learner's
side has moves to guess, that `notes`/`accept` indices are inside the game,
and that `accept` moves are legal learner moves.

## Lesson tools for calculation and visualisation

### think

Optional on `findMove`, `guessMove` and `quiz`: seconds (1-120) of quiet
thinking before the board (or the answers) accept input. A calm ring counts
down in the footer with a Ready button, so the learner is never made to
wait longer than they want; the default just nudges them to calculate
first. Hints start after the pause. In `guessMove` the pause comes before
every learner move, so keep it short there (5-15). A retry after a mistake
has no second pause.

```json
{"id":"u41-l3-e2","type":"findMove","fen":"...","think":20,
 "prompt":"Work out the whole line before you move.","line":["...","...","..."],
 "pattern":"calculation-mate-in-two"}
```

### blind

Optional on `findMove`, `quiz` and `tapSquare`: blindfold mode. Coordinates
are always shown and legal-move dots are not.

- `{"showFor": 5}`: the pieces of `fen` are on show for 5 seconds (with a
  countdown and a Hide now button), then fade out. The learner answers on
  the empty board: moves still work (tap a square, then the target), taps
  and choices too. A Peek button shows the pieces for a moment; each peek
  counts as a hint. The pieces come back when the answer is right; after a
  wrong answer they stay hidden (try again, or peek).
- `{"showFor": 0, "moves": ["e2e4","e7e5","g1f3"]}`: the moves are "read
  aloud" as numbered SAN ("1. e4 e5 2. Nf3"), appearing one by one, with a
  Read again button. The learner pictures the position after those moves
  from `fen` and answers about it. With `showFor` above 0 the `fen`
  position is shown first for that long. Moves played during a blind
  `findMove` line are added to the text ("Then: 3. Bxf7+ Kxf7").

With `moves`, everything else in the exercise (`solutions`, `line`,
`goal`, `squares`, `wrong`, the side to move and the default orientation)
is about the position *after* the moves. Set `"orientation":"white"` when
the learner should see the board from White's side whoever is to move.

```json
{"id":"u45-l1-e4","type":"tapSquare",
 "fen":"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
 "prompt":"Picture these moves. Then tap the square of the piece White's bishop attacks.",
 "orientation":"white",
 "blind":{"showFor":0,"moves":["e2e4","e7e5","g1f3","b8c6","f1b5"]},
 "squares":["c6"],"pattern":"visualise-short-line"}
```

`think` and `blind` can be combined: the learner looks, the pieces fade,
then the thinking pause starts.

The test checks the allowed exercise types and ranges, that `showFor: 0`
comes with `moves`, and that the moves are legal from `fen`.

## The outline

The app opens with `assets/course/outline.json` (every lesson's title, goal,
step counts and review patterns) and fetches a unit file only when one of its
lessons opens. After adding or changing a unit, run
`python3 tool/make_outline.py`; `test/course_outline_test.dart` fails while
the outline is out of date.
