package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

// Daily (correspondence) games and game lists.
//
//   - challenges and games get daysPerMove (0 for a live game).
//   - games get startedAt (ms, server clock; the games list pages by it) and
//     deadlineAt (ms, server clock; when the side to move runs out of time,
//     0 once the game is over).
//   - games.speed can be "correspondence".
//
// Games made before this migration get startedAt from their created date and
// deadlineAt from their clocks, so nothing already running is lost.
func init() {
	m.Register(func(app core.App) error {
		challenges, err := app.FindCollectionByNameOrId("challenges")
		if err != nil {
			return err
		}
		challenges.Fields.Add(&core.NumberField{Name: "daysPerMove", OnlyInt: true, Min: types.Pointer(0.0), Max: types.Pointer(14.0)})
		if err := app.Save(challenges); err != nil {
			return err
		}

		games, err := app.FindCollectionByNameOrId("games")
		if err != nil {
			return err
		}
		games.Fields.Add(&core.NumberField{Name: "daysPerMove", OnlyInt: true, Min: types.Pointer(0.0), Max: types.Pointer(14.0)})
		games.Fields.Add(&core.NumberField{Name: "startedAt", OnlyInt: true})
		games.Fields.Add(&core.NumberField{Name: "deadlineAt", OnlyInt: true})
		if f, ok := games.Fields.GetByName("speed").(*core.SelectField); ok {
			f.Values = []string{"bullet", "blitz", "rapid", "classical", "correspondence"}
		}
		games.AddIndex("idx_games_white_started", false, "whiteUser, startedAt", "")
		games.AddIndex("idx_games_black_started", false, "blackUser, startedAt", "")
		games.AddIndex("idx_games_deadline", false, "status, deadlineAt", "")
		if err := app.Save(games); err != nil {
			return err
		}

		return backfillGames(app)
	}, func(app core.App) error {
		games, err := app.FindCollectionByNameOrId("games")
		if err != nil {
			return err
		}
		// Daily games have no speed of the four live ones; they can't stay.
		if _, err := app.DB().NewQuery(`DELETE FROM games WHERE daysPerMove > 0`).Execute(); err != nil {
			return err
		}
		games.RemoveIndex("idx_games_white_started")
		games.RemoveIndex("idx_games_black_started")
		games.RemoveIndex("idx_games_deadline")
		games.Fields.RemoveByName("daysPerMove")
		games.Fields.RemoveByName("startedAt")
		games.Fields.RemoveByName("deadlineAt")
		if f, ok := games.Fields.GetByName("speed").(*core.SelectField); ok {
			f.Values = []string{"bullet", "blitz", "rapid", "classical"}
		}
		if err := app.Save(games); err != nil {
			return err
		}
		challenges, err := app.FindCollectionByNameOrId("challenges")
		if err != nil {
			return err
		}
		challenges.Fields.RemoveByName("daysPerMove")
		return app.Save(challenges)
	})
}

// backfillGames gives games made before this migration a startedAt (from
// their created date) and a deadlineAt (the side to move has its clock, or
// 30 s for a first move, from the start of its turn; 0 when the game is
// over). Games that already have a startedAt keep it.
func backfillGames(app core.App) error {
	_, err := app.DB().NewQuery(`
		UPDATE games SET startedAt = COALESCE(
			CAST(ROUND((julianday(created) - 2440587.5) * 86400000) AS INTEGER), 0)
		WHERE startedAt = 0 OR startedAt IS NULL`).Execute()
	if err != nil {
		return err
	}
	_, err = app.DB().NewQuery(`
		UPDATE games SET deadlineAt = CASE
			WHEN status != 'active' THEN 0
			WHEN json_array_length(moves) < 2 THEN turnStartedAt + 30000
			WHEN json_array_length(moves) % 2 = 0 THEN turnStartedAt + whiteMs
			ELSE turnStartedAt + blackMs
		END
		WHERE daysPerMove = 0`).Execute()
	return err
}
