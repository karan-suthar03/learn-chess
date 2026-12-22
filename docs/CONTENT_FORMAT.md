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

The test checks that every solution is legal, that `goal` moves do what they
say, and that `"mate"` solutions are checkmate.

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
