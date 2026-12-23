package main

import (
	"math"
	"strings"
	"time"

	"github.com/notnil/chess"
	"github.com/pocketbase/pocketbase/core"
)

// chatLine is one preset chat line in a game.
type chatLine struct {
	Side string `json:"side"`
	Key  string `json:"key"`
	At   int64  `json:"at"`
}

func gameMoves(g *core.Record) []string {
	var moves []string
	_ = g.UnmarshalJSONField("moves", &moves)
	return moves
}

// replay builds the position from the stored moves.
func replay(moves []string) (*chess.Game, error) {
	cg := chess.NewGame(chess.UseNotation(chess.UCINotation{}))
	for _, m := range moves {
		if err := cg.MoveStr(m); err != nil {
			return nil, err
		}
	}
	return cg, nil
}

func other(side string) string {
	if side == "white" {
		return "black"
	}
	return "white"
}

func sideToMove(ply int) string {
	if ply%2 == 0 {
		return "white"
	}
	return "black"
}

// sideOf is the account's colour in the game, or "" when it isn't playing.
func sideOf(g *core.Record, userID string) string {
	switch userID {
	case g.GetString("whiteUser"):
		return "white"
	case g.GetString("blackUser"):
		return "black"
	}
	return ""
}

func winFor(side string) string {
	if side == "white" {
		return "1-0"
	}
	return "0-1"
}

// newGame creates an active game. days > 0 makes a daily game (no clocks,
// days a move). Call inside a transaction.
func (o *Online) newGame(tx core.App, white, black *core.Record, initialMs, incrementMs, days int64, rated bool) (*core.Record, error) {
	col, err := tx.FindCachedCollectionByNameOrId("games")
	if err != nil {
		return nil, err
	}
	g := core.NewRecord(col)
	g.Set("white", white.Id)
	g.Set("black", black.Id)
	g.Set("whiteUser", white.GetString("user"))
	g.Set("blackUser", black.GetString("user"))
	speed := speedOf(initialMs, incrementMs)
	if days > 0 {
		initialMs, incrementMs, speed = 0, 0, "correspondence"
	}
	g.Set("initialMs", initialMs)
	g.Set("incrementMs", incrementMs)
	g.Set("daysPerMove", days)
	g.Set("speed", speed)
	g.Set("rated", rated)
	g.Set("status", "active")
	g.Set("result", "")
	g.Set("termination", "")
	g.Set("moves", []string{})
	g.Set("fen", chess.StartingPosition().String())
	g.Set("whiteMs", initialMs)
	g.Set("blackMs", initialMs)
	g.Set("turnStartedAt", ms(o.now()))
	g.Set("startedAt", ms(o.now()))
	g.Set("drawOffer", "")
	g.Set("ratingChange", nil)
	g.Set("chat", []chatLine{})
	g.Set("rematch", "")
	if err := tx.Save(g); err != nil {
		return nil, err
	}
	return g, nil
}

// gameDue says what the background check must do with an active game now:
// "abort" (a first move didn't come in 30 s, or in a daily game by the
// deadline), "flag" (the clock ran out, or a daily game's deadline passed)
// or "".
func gameDue(g *core.Record, now time.Time) string {
	if g.GetString("status") != "active" {
		return ""
	}
	ply := len(gameMoves(g))
	if isDaily(g) {
		if ms(now) < deadlineOf(g) {
			return ""
		}
		if ply < 2 {
			return "abort"
		}
		return "flag"
	}
	elapsed := ms(now) - int64(g.GetInt("turnStartedAt"))
	if ply < 2 {
		if elapsed > firstMoveTimeout.Milliseconds() {
			return "abort"
		}
		return ""
	}
	if elapsed >= int64(g.GetInt(sideToMove(ply)+"Ms")) {
		return "flag"
	}
	return ""
}

// settleDue applies what gameDue says. Call inside a transaction with a
// freshly read game.
func (o *Online) settleDue(tx core.App, g *core.Record, now time.Time) error {
	switch gameDue(g, now) {
	case "abort":
		return o.abortGame(tx, g)
	case "flag":
		return o.flag(tx, g, now)
	}
	return nil
}

// flag ends the game on time for the side to move. If the other side has
// only its king left, it's a draw.
func (o *Online) flag(tx core.App, g *core.Record, now time.Time) error {
	loser := sideToMove(len(gameMoves(g)))
	winner := other(loser)
	result := winFor(winner)
	if pos, err := chess.FEN(g.GetString("fen")); err == nil &&
		onlyKing(chess.NewGame(pos).Position().Board(), winner) {
		result = "1/2-1/2"
	}
	return o.finish(tx, g, result, "timeout", now)
}

func onlyKing(b *chess.Board, side string) bool {
	color := chess.White
	if side == "black" {
		color = chess.Black
	}
	for _, p := range b.SquareMap() {
		if p.Color() == color && p.Type() != chess.King {
			return false
		}
	}
	return true
}

// stopClock charges the side to move for the time used so far, so a game
// that has ended shows the clocks as they were at the end.
func (o *Online) stopClock(g *core.Record, now time.Time) {
	ply := len(gameMoves(g))
	if ply >= 2 && !isDaily(g) {
		side := sideToMove(ply)
		left := int64(g.GetInt(side+"Ms")) - (ms(now) - int64(g.GetInt("turnStartedAt")))
		g.Set(side+"Ms", max(left, 0))
	}
	g.Set("turnStartedAt", ms(now))
}

func (o *Online) abortGame(tx core.App, g *core.Record) error {
	o.stopClock(g, o.now())
	g.Set("status", "aborted")
	g.Set("result", "")
	g.Set("termination", "aborted")
	g.Set("drawOffer", "")
	return tx.Save(g)
}

// finish ends an active game and, for rated games, updates both ratings.
func (o *Online) finish(tx core.App, g *core.Record, result, termination string, now time.Time) error {
	o.stopClock(g, now)
	g.Set("status", "finished")
	g.Set("result", result)
	g.Set("termination", termination)
	g.Set("drawOffer", "")
	if g.GetBool("rated") {
		white, err := tx.FindRecordById("players", g.GetString("white"))
		if err != nil {
			return err
		}
		black, err := tx.FindRecordById("players", g.GetString("black"))
		if err != nil {
			return err
		}
		speed := g.GetString("speed")
		wr, br := ratingsOf(white), ratingsOf(black)
		w, b := wr[speed], br[speed]
		score := map[string]float64{"1-0": 1, "0-1": 0, "1/2-1/2": 0.5}[result]
		nw, nb := w.update(b, score), b.update(w, 1-score)
		wr[speed], br[speed] = nw, nb
		white.Set("ratings", wr)
		black.Set("ratings", br)
		if err := tx.Save(white); err != nil {
			return err
		}
		if err := tx.Save(black); err != nil {
			return err
		}
		round := func(x float64) int { return int(math.Round(x)) }
		g.Set("ratingChange", map[string]int{
			"white":       round(nw.R) - round(w.R),
			"black":       round(nb.R) - round(b.R),
			"whiteBefore": round(w.R),
			"blackBefore": round(b.R),
		})
	}
	return tx.Save(g)
}

// gameAction runs fn on a freshly read game inside a transaction, for one of
// its two players, and answers with the game.
func (o *Online) gameAction(e *core.RequestEvent, fn func(tx core.App, g *core.Record, me *core.Record, side string) error) error {
	id := e.Request.PathValue("id")
	var out *core.Record
	err := o.app.RunInTransaction(func(tx core.App) error {
		me, err := o.requirePlayer(tx, e)
		if err != nil {
			return err
		}
		g, err := tx.FindRecordById("games", id)
		if err != nil {
			return errNotFound("We couldn't find that game.")
		}
		side := sideOf(g, e.Auth.Id)
		if side == "" {
			return errForbidden("You're not playing in this game.")
		}
		if err := fn(tx, g, me, side); err != nil {
			return err
		}
		out = g
		return nil
	})
	if err != nil {
		return err
	}
	return o.ok(e, map[string]any{"game": withPlayers(o.app, out, "white", "black")})
}

var errGameOver = errBad("This game is over.")

func (o *Online) handleMove(e *core.RequestEvent) error {
	var body struct {
		UCI string `json:"uci"`
		Ply *int   `json:"ply"`
	}
	if err := e.BindBody(&body); err != nil || body.Ply == nil {
		return errBad("A move needs uci and ply.")
	}
	uci := strings.ToLower(strings.TrimSpace(body.UCI))
	return o.gameAction(e, func(tx core.App, g, me *core.Record, side string) error {
		now := o.now()
		if g.GetString("status") != "active" {
			return errGameOver
		}
		// A clock that ran out, or a first move that came too late, ends the
		// game before this move counts. The answer shows the result.
		if gameDue(g, now) != "" {
			return o.settleDue(tx, g, now)
		}
		moves := gameMoves(g)
		ply := len(moves)
		if *body.Ply != ply {
			return errConflict("The game moved on. Refresh and try again.")
		}
		if sideToMove(ply) != side {
			return errBad("It's not your turn.")
		}
		cg, err := replay(moves)
		if err != nil {
			return err
		}
		if err := cg.MoveStr(uci); err != nil {
			return errBad("That move isn't allowed in this position.")
		}
		// The clock runs once each side has made its first move. Daily games
		// have no clock.
		if ply >= 2 && !isDaily(g) {
			left := int64(g.GetInt(side+"Ms")) - (ms(now) - int64(g.GetInt("turnStartedAt")))
			g.Set(side+"Ms", left+int64(g.GetInt("incrementMs")))
		}
		moves = append(moves, uci)
		g.Set("moves", moves)
		g.Set("fen", cg.FEN())
		g.Set("turnStartedAt", ms(now))
		// A move turns down the opponent's draw offer.
		if g.GetString("drawOffer") == other(side) {
			g.Set("drawOffer", "")
		}
		if err := o.touch(tx, me.Id); err != nil {
			return err
		}
		if result, term := outcome(cg); term != "" {
			return o.finish(tx, g, result, term, now)
		}
		return tx.Save(g)
	})
}

// outcome is the game's result after a move, with automatic draws.
func outcome(cg *chess.Game) (result, termination string) {
	switch cg.Method() {
	case chess.Checkmate:
		return cg.Outcome().String(), "checkmate"
	case chess.Stalemate:
		return "1/2-1/2", "stalemate"
	case chess.InsufficientMaterial:
		return "1/2-1/2", "insufficient"
	case chess.FivefoldRepetition:
		return "1/2-1/2", "repetition"
	case chess.SeventyFiveMoveRule:
		return "1/2-1/2", "fifty"
	}
	for _, m := range cg.EligibleDraws() {
		switch m {
		case chess.ThreefoldRepetition:
			return "1/2-1/2", "repetition"
		case chess.FiftyMoveRule:
			return "1/2-1/2", "fifty"
		}
	}
	return "", ""
}

func (o *Online) handleResign(e *core.RequestEvent) error {
	return o.gameAction(e, func(tx core.App, g, me *core.Record, side string) error {
		if g.GetString("status") != "active" {
			return errGameOver
		}
		return o.finish(tx, g, winFor(other(side)), "resign", o.now())
	})
}

func (o *Online) handleDraw(e *core.RequestEvent) error {
	var body struct {
		Accept *bool `json:"accept"`
	}
	if err := e.BindBody(&body); err != nil || body.Accept == nil {
		return errBad("Say accept true or false.")
	}
	return o.gameAction(e, func(tx core.App, g, me *core.Record, side string) error {
		if g.GetString("status") != "active" {
			return errGameOver
		}
		offer := g.GetString("drawOffer")
		if *body.Accept {
			switch offer {
			case other(side):
				return o.finish(tx, g, "1/2-1/2", "agreement", o.now())
			case "":
				g.Set("drawOffer", side)
			default:
				return nil // already offered
			}
		} else {
			if offer == "" {
				return nil
			}
			g.Set("drawOffer", "")
		}
		return tx.Save(g)
	})
}

func (o *Online) handleAbort(e *core.RequestEvent) error {
	return o.gameAction(e, func(tx core.App, g, me *core.Record, side string) error {
		if g.GetString("status") != "active" {
			return errGameOver
		}
		if len(gameMoves(g)) >= 2 {
			return errBad("It's too late to abort. You can resign instead.")
		}
		return o.abortGame(tx, g)
	})
}

func (o *Online) handleClaim(e *core.RequestEvent) error {
	return o.gameAction(e, func(tx core.App, g, me *core.Record, side string) error {
		now := o.now()
		if g.GetString("status") != "active" {
			return errGameOver
		}
		if gameDue(g, now) != "" {
			return o.settleDue(tx, g, now)
		}
		if isDaily(g) {
			return errBad("Daily games have nothing to claim: the game ends by itself when the time to move runs out.")
		}
		ply := len(gameMoves(g))
		if sideToMove(ply) == side {
			return errBad("It's your move, so there's nothing to claim.")
		}
		if ply < 2 {
			return errBad("If they don't make their first move, the game is called off by itself.")
		}
		opp, err := tx.FindRecordById("players", g.GetString(other(side)))
		if err != nil {
			return err
		}
		seen := opp.GetDateTime("seenAt")
		if !seen.IsZero() && now.Sub(seen.Time()) < claimAfter {
			return errBad("Your opponent is still here. Give them a little more time.")
		}
		return o.finish(tx, g, winFor(side), "abandoned", now)
	})
}

func (o *Online) handleChat(e *core.RequestEvent) error {
	var body struct {
		Key string `json:"key"`
	}
	if err := e.BindBody(&body); err != nil || !chatKeys[body.Key] {
		return errBad("Pick one of the chat lines.")
	}
	return o.gameAction(e, func(tx core.App, g, me *core.Record, side string) error {
		var chat []chatLine
		_ = g.UnmarshalJSONField("chat", &chat)
		if len(chat) >= maxChat {
			return errBad("That's enough chat for one game.")
		}
		chat = append(chat, chatLine{Side: side, Key: body.Key, At: ms(o.now())})
		g.Set("chat", chat)
		return tx.Save(g)
	})
}

// handleRematch asks the opponent for a rematch with colours swapped, or
// starts it when they already asked.
func (o *Online) handleRematch(e *core.RequestEvent) error {
	id := e.Request.PathValue("id")
	var game, challenge *core.Record
	err := o.app.RunInTransaction(func(tx core.App) error {
		me, err := o.requirePlayer(tx, e)
		if err != nil {
			return err
		}
		g, err := tx.FindRecordById("games", id)
		if err != nil {
			return errNotFound("We couldn't find that game.")
		}
		side := sideOf(g, e.Auth.Id)
		if side == "" {
			return errForbidden("You're not playing in this game.")
		}
		if g.GetString("status") == "active" {
			return errBad("You can ask for a rematch when the game is over.")
		}
		now := o.now()
		if cid := g.GetString("rematch"); cid != "" {
			c, err := tx.FindRecordById("challenges", cid)
			if err == nil && c.GetString("status") == "open" && int64(c.GetInt("expiresAt")) > ms(now) {
				if c.GetString("fromUser") == e.Auth.Id {
					challenge = c
					return nil
				}
				game, err = o.acceptChallenge(tx, c, me)
				return err
			}
		}
		opp, err := tx.FindRecordById("players", g.GetString(other(side)))
		if err != nil {
			return err
		}
		c, err := o.newChallenge(tx, me, opp, int64(g.GetInt("initialMs")), int64(g.GetInt("incrementMs")),
			int64(g.GetInt("daysPerMove")), g.GetBool("rated"), other(side))
		if err != nil {
			return err
		}
		c.Set("rematchOf", g.Id)
		if err := tx.Save(c); err != nil {
			return err
		}
		g.Set("rematch", c.Id)
		if err := tx.Save(g); err != nil {
			return err
		}
		challenge = c
		return nil
	})
	if err != nil {
		return err
	}
	if game != nil {
		return o.ok(e, map[string]any{"game": withPlayers(o.app, game, "white", "black")})
	}
	return o.ok(e, map[string]any{"challenge": withPlayers(o.app, challenge, "from", "to")})
}
