package main

import (
	"database/sql"
	"errors"
	"sort"
	"strings"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

// ---------------------------------------------------------------------------
// Pairing

// window is how far apart two ratings may be for this seek: ±150, wider by
// 50 every 2 s of waiting.
func (s *seekEntry) window(now time.Time) float64 {
	return 150 + 50*float64(now.Sub(s.since)/(2*time.Second))
}

// matchLocked pairs waiting seeks and drops seeks not renewed for 30 s.
// o.mu must be held.
func (o *Online) matchLocked(now time.Time) {
	list := make([]*seekEntry, 0, len(o.pool))
	for id, s := range o.pool {
		if now.Sub(s.renewed) > seekTimeout {
			delete(o.pool, id)
			continue
		}
		list = append(list, s)
	}
	sort.Slice(list, func(i, j int) bool {
		if !list[i].since.Equal(list[j].since) {
			return list[i].since.Before(list[j].since)
		}
		return list[i].player < list[j].player
	})
	taken := map[string]bool{}
	for i, a := range list {
		if taken[a.player] {
			continue
		}
		for _, b := range list[i+1:] {
			if taken[b.player] || a.player == b.player || a.user == b.user ||
				a.initialMs != b.initialMs || a.incrementMs != b.incrementMs || a.rated != b.rated {
				continue
			}
			diff := a.rating - b.rating
			if diff < 0 {
				diff = -diff
			}
			if diff > a.window(now) || diff > b.window(now) {
				continue
			}
			gameID, err := o.pairUp(a, b)
			if err != nil {
				o.app.Logger().Error("online: pair seeks", "error", err)
				continue
			}
			taken[a.player], taken[b.player] = true, true
			delete(o.pool, a.player)
			delete(o.pool, b.player)
			o.matched[a.player] = matchedGame{game: gameID, at: now}
			o.matched[b.player] = matchedGame{game: gameID, at: now}
			break
		}
	}
}

func (o *Online) pairUp(a, b *seekEntry) (string, error) {
	var id string
	err := o.app.RunInTransaction(func(tx core.App) error {
		pa, err := tx.FindRecordById("players", a.player)
		if err != nil {
			return err
		}
		pb, err := tx.FindRecordById("players", b.player)
		if err != nil {
			return err
		}
		white, black := pa, pb
		if o.randIntN(2) == 1 {
			white, black = pb, pa
		}
		g, err := o.newGame(tx, white, black, a.initialMs, a.incrementMs, 0, a.rated)
		if err != nil {
			return err
		}
		id = g.Id
		return nil
	})
	return id, err
}

// matchedLocked returns the game found for the player, if it is still on.
func (o *Online) matchedLocked(playerID string) *core.Record {
	m, ok := o.matched[playerID]
	if !ok {
		return nil
	}
	g, err := o.app.FindRecordById("games", m.game)
	if err != nil || g.GetString("status") != "active" {
		delete(o.matched, playerID)
		return nil
	}
	return g
}

func (o *Online) seekAnswer(e *core.RequestEvent, playerID string) error {
	if g := o.matchedLocked(playerID); g != nil {
		return o.ok(e, map[string]any{"status": "matched", "game": withPlayers(o.app, g, "white", "black")})
	}
	if _, ok := o.pool[playerID]; ok {
		return o.ok(e, map[string]any{"status": "waiting"})
	}
	return o.ok(e, map[string]any{"status": "none"})
}

func (o *Online) handleSeek(e *core.RequestEvent) error {
	var body struct {
		InitialMs   int64 `json:"initialMs"`
		IncrementMs int64 `json:"incrementMs"`
		Rated       bool  `json:"rated"`
		DaysPerMove int64 `json:"daysPerMove"`
	}
	if err := e.BindBody(&body); err != nil {
		return errBad("We couldn't read that request.")
	}
	if body.DaysPerMove != 0 {
		return errBad("Quick pairing is for live games. Send a friend a challenge for a daily game.")
	}
	if err := checkTimeControl(body.InitialMs, body.IncrementMs); err != nil {
		return err
	}
	me, err := o.requirePlayer(o.app, e)
	if err != nil {
		return err
	}
	o.mu.Lock()
	defer o.mu.Unlock()
	now := o.now()
	if o.matchedLocked(me.Id) == nil {
		// Daily games go on for days, so only a live game stands in the way.
		n, err := o.app.CountRecords("games", dbx.NewExp(
			"status = 'active' AND daysPerMove = 0 AND (whiteUser = {:u} OR blackUser = {:u})",
			dbx.Params{"u": e.Auth.Id}))
		if err != nil {
			return err
		}
		if n > 0 {
			return errBad("You're already in a game. Finish it first.")
		}
		s := o.pool[me.Id]
		if s == nil || s.initialMs != body.InitialMs || s.incrementMs != body.IncrementMs || s.rated != body.Rated {
			s = &seekEntry{
				player:      me.Id,
				user:        e.Auth.Id,
				initialMs:   body.InitialMs,
				incrementMs: body.IncrementMs,
				rated:       body.Rated,
				rating:      ratingsOf(me)[speedOf(body.InitialMs, body.IncrementMs)].R,
				since:       now,
			}
			o.pool[me.Id] = s
		}
		s.renewed = now
		o.matchLocked(now)
	}
	return o.seekAnswer(e, me.Id)
}

func (o *Online) handleSeekStatus(e *core.RequestEvent) error {
	me, err := o.requirePlayer(o.app, e)
	if err != nil {
		return err
	}
	o.mu.Lock()
	defer o.mu.Unlock()
	return o.seekAnswer(e, me.Id)
}

func (o *Online) handleSeekCancel(e *core.RequestEvent) error {
	me, err := o.requirePlayer(o.app, e)
	if err != nil {
		return err
	}
	o.mu.Lock()
	delete(o.pool, me.Id)
	delete(o.matched, me.Id)
	o.mu.Unlock()
	return o.ok(e, map[string]any{})
}

// ---------------------------------------------------------------------------
// Challenges

// newChallenge makes an open challenge from one player to another (to may be
// nil for a link anyone can accept). color is the challenger's colour. days >
// 0 makes it a daily game (no clocks); it then stays open 7 days, not 10
// minutes.
func (o *Online) newChallenge(tx core.App, from, to *core.Record, initialMs, incrementMs, days int64, rated bool, color string) (*core.Record, error) {
	col, err := tx.FindCachedCollectionByNameOrId("challenges")
	if err != nil {
		return nil, err
	}
	c := core.NewRecord(col)
	c.Set("from", from.Id)
	c.Set("fromUser", from.GetString("user"))
	if to != nil {
		c.Set("to", to.Id)
		c.Set("toUser", to.GetString("user"))
	}
	life := challengeLife
	if days > 0 {
		initialMs, incrementMs, life = 0, 0, dailyChallengeLife
	}
	c.Set("initialMs", initialMs)
	c.Set("incrementMs", incrementMs)
	c.Set("daysPerMove", days)
	c.Set("rated", rated)
	c.Set("color", color)
	c.Set("status", "open")
	c.Set("expiresAt", ms(o.now().Add(life)))
	if err := tx.Save(c); err != nil {
		return nil, err
	}
	return c, nil
}

// acceptChallenge starts the game for an open challenge. Call inside a
// transaction with a freshly read challenge.
func (o *Online) acceptChallenge(tx core.App, c, me *core.Record) (*core.Record, error) {
	if c.GetString("status") != "open" {
		return nil, errBad("This challenge is no longer open.")
	}
	if int64(c.GetInt("expiresAt")) <= ms(o.now()) {
		return nil, errBad("This challenge has expired.")
	}
	if c.GetString("from") == me.Id {
		return nil, errBad("You can't accept your own challenge.")
	}
	if to := c.GetString("to"); to != "" && to != me.Id {
		return nil, errForbidden("This challenge is for someone else.")
	}
	from, err := tx.FindRecordById("players", c.GetString("from"))
	if err != nil {
		return nil, err
	}
	white, black := from, me
	switch c.GetString("color") {
	case "black":
		white, black = me, from
	case "random":
		if o.randIntN(2) == 1 {
			white, black = me, from
		}
	}
	g, err := o.newGame(tx, white, black, int64(c.GetInt("initialMs")), int64(c.GetInt("incrementMs")),
		int64(c.GetInt("daysPerMove")), c.GetBool("rated"))
	if err != nil {
		return nil, err
	}
	c.Set("status", "accepted")
	c.Set("game", g.Id)
	c.Set("to", me.Id)
	c.Set("toUser", me.GetString("user"))
	if err := tx.Save(c); err != nil {
		return nil, err
	}
	return g, nil
}

func (o *Online) handleChallenge(e *core.RequestEvent) error {
	var body struct {
		To          string `json:"to"`
		InitialMs   int64  `json:"initialMs"`
		IncrementMs int64  `json:"incrementMs"`
		Rated       bool   `json:"rated"`
		Color       string `json:"color"`
		DaysPerMove int64  `json:"daysPerMove"`
	}
	if err := e.BindBody(&body); err != nil {
		return errBad("We couldn't read that request.")
	}
	// A daily game has days a move instead of a clock.
	if body.DaysPerMove != 0 {
		if err := checkDays(body.DaysPerMove); err != nil {
			return err
		}
		body.InitialMs, body.IncrementMs = 0, 0
	} else if err := checkTimeControl(body.InitialMs, body.IncrementMs); err != nil {
		return err
	}
	if body.Color == "" {
		body.Color = "random"
	}
	if body.Color != "white" && body.Color != "black" && body.Color != "random" {
		return errBad("Colour is white, black or random.")
	}
	var out *core.Record
	err := o.app.RunInTransaction(func(tx core.App) error {
		me, err := o.requirePlayer(tx, e)
		if err != nil {
			return err
		}
		var to *core.Record
		if name := strings.TrimSpace(body.To); name != "" {
			to, err = findPlayerByName(tx, name)
			if err != nil {
				return err
			}
			if to == nil {
				return errNotFound("Nobody is called " + name + ".")
			}
			if to.Id == me.Id {
				return errBad("You can't challenge yourself.")
			}
		}
		out, err = o.newChallenge(tx, me, to, body.InitialMs, body.IncrementMs, body.DaysPerMove, body.Rated, body.Color)
		return err
	})
	if err != nil {
		return err
	}
	return o.ok(e, map[string]any{"challenge": withPlayers(o.app, out, "from", "to")})
}

// challengeAction runs fn on a freshly read challenge inside a transaction.
func (o *Online) challengeAction(e *core.RequestEvent, fn func(tx core.App, c, me *core.Record) error) (*core.Record, error) {
	id := e.Request.PathValue("id")
	var out *core.Record
	err := o.app.RunInTransaction(func(tx core.App) error {
		me, err := o.requirePlayer(tx, e)
		if err != nil {
			return err
		}
		c, err := tx.FindRecordById("challenges", id)
		if err != nil {
			return errNotFound("We couldn't find that challenge.")
		}
		if err := fn(tx, c, me); err != nil {
			return err
		}
		out = c
		return nil
	})
	return out, err
}

func (o *Online) handleChallengeAccept(e *core.RequestEvent) error {
	var game *core.Record
	_, err := o.challengeAction(e, func(tx core.App, c, me *core.Record) error {
		g, err := o.acceptChallenge(tx, c, me)
		game = g
		return err
	})
	if err != nil {
		return err
	}
	return o.ok(e, map[string]any{"game": withPlayers(o.app, game, "white", "black")})
}

func (o *Online) handleChallengeDecline(e *core.RequestEvent) error {
	c, err := o.challengeAction(e, func(tx core.App, c, me *core.Record) error {
		if c.GetString("to") != me.Id {
			return errForbidden("Only the player who was challenged can decline.")
		}
		if c.GetString("status") != "open" {
			return errBad("This challenge is no longer open.")
		}
		c.Set("status", "declined")
		return tx.Save(c)
	})
	if err != nil {
		return err
	}
	return o.ok(e, map[string]any{"challenge": withPlayers(o.app, c, "from", "to")})
}

func (o *Online) handleChallengeCancel(e *core.RequestEvent) error {
	c, err := o.challengeAction(e, func(tx core.App, c, me *core.Record) error {
		if c.GetString("from") != me.Id {
			return errForbidden("Only the player who sent the challenge can cancel it.")
		}
		if c.GetString("status") != "open" {
			return errBad("This challenge is no longer open.")
		}
		c.Set("status", "canceled")
		return tx.Save(c)
	})
	if err != nil {
		return err
	}
	return o.ok(e, map[string]any{"challenge": withPlayers(o.app, c, "from", "to")})
}

// ---------------------------------------------------------------------------
// Friends

func (o *Online) handleFriend(e *core.RequestEvent) error {
	var body struct {
		Username string `json:"username"`
	}
	if err := e.BindBody(&body); err != nil {
		return errBad("We couldn't read that request.")
	}
	var out *core.Record
	err := o.app.RunInTransaction(func(tx core.App) error {
		me, err := o.requirePlayer(tx, e)
		if err != nil {
			return err
		}
		name := strings.TrimSpace(body.Username)
		them, err := findPlayerByName(tx, name)
		if err != nil {
			return err
		}
		if them == nil {
			return errNotFound("Nobody is called " + name + ".")
		}
		if them.Id == me.Id {
			return errBad("You can't add yourself as a friend.")
		}
		a, b := me, them
		if b.Id < a.Id {
			a, b = b, a
		}
		f, err := tx.FindFirstRecordByFilter("friends", "a = {:a} && b = {:b}",
			dbx.Params{"a": a.Id, "b": b.Id})
		switch {
		case errors.Is(err, sql.ErrNoRows):
			col, err := tx.FindCachedCollectionByNameOrId("friends")
			if err != nil {
				return err
			}
			f = core.NewRecord(col)
			f.Set("a", a.Id)
			f.Set("b", b.Id)
			f.Set("aUser", a.GetString("user"))
			f.Set("bUser", b.GetString("user"))
			f.Set("requestedBy", e.Auth.Id)
			f.Set("status", "pending")
		case err != nil:
			return err
		case f.GetString("status") == "pending" && f.GetString("requestedBy") != e.Auth.Id:
			// They already asked: asking back accepts.
			f.Set("status", "accepted")
		default:
			out = f
			return nil
		}
		if err := tx.Save(f); err != nil {
			return err
		}
		out = f
		return nil
	})
	if err != nil {
		return err
	}
	return o.ok(e, map[string]any{"friend": withPlayers(o.app, out, "a", "b")})
}

func (o *Online) friendAction(e *core.RequestEvent, fn func(tx core.App, f *core.Record) error) (*core.Record, error) {
	id := e.Request.PathValue("id")
	var out *core.Record
	err := o.app.RunInTransaction(func(tx core.App) error {
		f, err := tx.FindRecordById("friends", id)
		if err != nil || (f.GetString("aUser") != e.Auth.Id && f.GetString("bUser") != e.Auth.Id) {
			return errNotFound("We couldn't find that friend.")
		}
		out = f
		return fn(tx, f)
	})
	return out, err
}

func (o *Online) handleFriendAccept(e *core.RequestEvent) error {
	f, err := o.friendAction(e, func(tx core.App, f *core.Record) error {
		if f.GetString("status") == "accepted" {
			return nil
		}
		if f.GetString("requestedBy") == e.Auth.Id {
			return errBad("They need to accept your request.")
		}
		f.Set("status", "accepted")
		return tx.Save(f)
	})
	if err != nil {
		return err
	}
	return o.ok(e, map[string]any{"friend": withPlayers(o.app, f, "a", "b")})
}

func (o *Online) handleFriendRemove(e *core.RequestEvent) error {
	_, err := o.friendAction(e, func(tx core.App, f *core.Record) error {
		return tx.Delete(f)
	})
	if err != nil {
		return err
	}
	return o.ok(e, map[string]any{})
}
