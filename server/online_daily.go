package main

// Daily (correspondence) games, deadlines and the games list. A daily game
// has no clocks: each side has daysPerMove days from the start of its turn
// to move. See docs/ONLINE.md ("Daily games").

import (
	"strconv"
	"time"

	"github.com/pocketbase/dbx"
	"github.com/pocketbase/pocketbase/core"
)

const (
	dayMs              = int64(24 * time.Hour / time.Millisecond)
	dailyChallengeLife = 7 * 24 * time.Hour
	gamesPage          = 30
)

// dailyDays are the days a move a daily game can have.
var dailyDays = map[int64]bool{1: true, 2: true, 3: true, 5: true, 7: true, 14: true}

func checkDays(days int64) error {
	if !dailyDays[days] {
		return errBad("Pick 1, 2, 3, 5, 7 or 14 days a move.")
	}
	return nil
}

func isDaily(g *core.Record) bool { return g.GetInt("daysPerMove") > 0 }

// deadlineOf is when the side to move runs out of time (ms since epoch,
// server clock), or 0 once the game is over. Live games: the end of its
// clock, or 30 s for a first move. Daily games: daysPerMove days from the
// start of its turn, first moves too.
func deadlineOf(g *core.Record) int64 {
	if g.GetString("status") != "active" {
		return 0
	}
	start := int64(g.GetInt("turnStartedAt"))
	if days := int64(g.GetInt("daysPerMove")); days > 0 {
		return start + days*dayMs
	}
	ply := len(gameMoves(g))
	if ply < 2 {
		return start + firstMoveTimeout.Milliseconds()
	}
	return start + int64(g.GetInt(sideToMove(ply)+"Ms"))
}

// bindDeadline keeps deadlineAt up to date on every save of a game, so the
// records API and realtime subscribers see it too.
func bindDeadline(app core.App) {
	set := func(e *core.RecordEvent) error {
		e.Record.Set("deadlineAt", deadlineOf(e.Record))
		return e.Next()
	}
	app.OnRecordCreate("games").BindFunc(set)
	app.OnRecordUpdate("games").BindFunc(set)
}

// handleGames lists the player's own games, newest first (by startedAt), 30
// at a time. status is active, finished (finished or aborted) or empty for
// both; before (ms) asks for games started before that, so the next page is
// before = startedAt of the last game on this one.
func (o *Online) handleGames(e *core.RequestEvent) error {
	q := e.Request.URL.Query()
	status := q.Get("status")
	if status != "" && status != "active" && status != "finished" {
		return errBad("Status is active or finished.")
	}
	var before int64
	if s := q.Get("before"); s != "" {
		v, err := strconv.ParseInt(s, 10, 64)
		if err != nil || v <= 0 {
			return errBad("Before is a time in milliseconds.")
		}
		before = v
	}
	if _, err := o.requirePlayer(o.app, e); err != nil {
		return err
	}
	query := o.app.RecordQuery("games").
		AndWhere(dbx.NewExp("(games.whiteUser = {:u} OR games.blackUser = {:u})", dbx.Params{"u": e.Auth.Id}))
	switch status {
	case "active":
		query = query.AndWhere(dbx.HashExp{"games.status": "active"})
	case "finished":
		query = query.AndWhere(dbx.In("games.status", "finished", "aborted"))
	}
	if before > 0 {
		query = query.AndWhere(dbx.NewExp("games.startedAt < {:b}", dbx.Params{"b": before}))
	}
	var recs []*core.Record
	if err := query.OrderBy("games.startedAt DESC", "games.id DESC").Limit(gamesPage).All(&recs); err != nil {
		return err
	}
	players := map[string]*core.Record{}
	list := make([]map[string]any, 0, len(recs))
	for _, g := range recs {
		exp := map[string]any{}
		for _, f := range []string{"white", "black"} {
			id := g.GetString(f)
			p, ok := players[id]
			if !ok {
				var err error
				if p, err = o.app.FindRecordById("players", id); err != nil {
					continue
				}
				players[id] = p
			}
			exp[f] = p
		}
		g.SetExpand(exp)
		item := g.PublicExport()
		item["myTurn"] = g.GetString("status") == "active" &&
			sideToMove(len(gameMoves(g))) == sideOf(g, e.Auth.Id)
		list = append(list, item)
	}
	return o.ok(e, map[string]any{"games": list})
}
