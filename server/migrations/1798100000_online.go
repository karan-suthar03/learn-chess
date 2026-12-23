package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

// Online play: players, games, challenges and friends.
//
// Everyone who is logged in can read these with the records API and realtime
// (within the rules below), but nobody can write them there: create, update
// and delete rules are left unset, which allows superusers only. Every change
// goes through the /api/online routes, where the server checks it.
func init() {
	m.Register(func(app core.App) error {
		users, err := app.FindCollectionByNameOrId("users")
		if err != nil {
			return err
		}
		loggedIn := `@request.auth.id != ""`

		// players: one per account that plays online.
		players := core.NewBaseCollection("players")
		players.ListRule = types.Pointer(loggedIn)
		players.ViewRule = types.Pointer(loggedIn)
		players.Fields.Add(&core.RelationField{
			Name:          "user",
			CollectionId:  users.Id,
			MaxSelect:     1,
			Required:      true,
			CascadeDelete: true,
		})
		players.Fields.Add(&core.TextField{
			Name:     "username",
			Required: true,
			Min:      3,
			Max:      20,
			Pattern:  `^[A-Za-z0-9_-]+$`,
		})
		players.Fields.Add(&core.TextField{Name: "uname", Required: true, Max: 20})
		players.Fields.Add(&core.JSONField{Name: "ratings", MaxSize: 1 << 14})
		players.Fields.Add(&core.DateField{Name: "seenAt"})
		players.Fields.Add(&core.AutodateField{Name: "created", OnCreate: true})
		players.Fields.Add(&core.AutodateField{Name: "updated", OnCreate: true, OnUpdate: true})
		players.AddIndex("idx_players_user", true, "user", "")
		players.AddIndex("idx_players_uname", true, "uname", "")
		if err := app.Save(players); err != nil {
			return err
		}

		// games: one per game, started by pairing, a challenge or a rematch.
		games := core.NewBaseCollection("games")
		games.ListRule = types.Pointer("whiteUser = @request.auth.id || blackUser = @request.auth.id")
		games.ViewRule = types.Pointer(loggedIn)
		for _, name := range []string{"white", "black"} {
			games.Fields.Add(&core.RelationField{
				Name:          name,
				CollectionId:  players.Id,
				MaxSelect:     1,
				Required:      true,
				CascadeDelete: true,
			})
		}
		for _, name := range []string{"whiteUser", "blackUser"} {
			games.Fields.Add(&core.RelationField{
				Name:          name,
				CollectionId:  users.Id,
				MaxSelect:     1,
				Required:      true,
				CascadeDelete: true,
			})
		}
		for _, name := range []string{"initialMs", "incrementMs", "whiteMs", "blackMs", "turnStartedAt"} {
			games.Fields.Add(&core.NumberField{Name: name, OnlyInt: true})
		}
		games.Fields.Add(&core.SelectField{
			Name:      "speed",
			MaxSelect: 1,
			Values:    []string{"bullet", "blitz", "rapid", "classical"},
		})
		games.Fields.Add(&core.BoolField{Name: "rated"})
		games.Fields.Add(&core.SelectField{
			Name:      "status",
			MaxSelect: 1,
			Required:  true,
			Values:    []string{"active", "finished", "aborted"},
		})
		games.Fields.Add(&core.SelectField{
			Name:      "result",
			MaxSelect: 1,
			Values:    []string{"1-0", "0-1", "1/2-1/2"},
		})
		games.Fields.Add(&core.SelectField{
			Name:      "termination",
			MaxSelect: 1,
			Values: []string{"checkmate", "resign", "timeout", "stalemate", "agreement",
				"repetition", "fifty", "insufficient", "abandoned", "aborted"},
		})
		games.Fields.Add(&core.JSONField{Name: "moves", MaxSize: 1 << 16})
		games.Fields.Add(&core.TextField{Name: "fen", Max: 100})
		games.Fields.Add(&core.SelectField{
			Name:      "drawOffer",
			MaxSelect: 1,
			Values:    []string{"white", "black"},
		})
		games.Fields.Add(&core.JSONField{Name: "ratingChange", MaxSize: 1 << 10})
		games.Fields.Add(&core.JSONField{Name: "chat", MaxSize: 1 << 14})
		games.Fields.Add(&core.TextField{Name: "rematch", Max: 30})
		games.Fields.Add(&core.AutodateField{Name: "created", OnCreate: true})
		games.Fields.Add(&core.AutodateField{Name: "updated", OnCreate: true, OnUpdate: true})
		games.AddIndex("idx_games_white", false, "whiteUser, created", "")
		games.AddIndex("idx_games_black", false, "blackUser, created", "")
		games.AddIndex("idx_games_status", false, "status", "")
		if err := app.Save(games); err != nil {
			return err
		}

		// challenges: an invitation to a game, to one player or as an open link.
		challenges := core.NewBaseCollection("challenges")
		challenges.ListRule = types.Pointer("fromUser = @request.auth.id || toUser = @request.auth.id")
		challenges.ViewRule = types.Pointer(loggedIn)
		challenges.Fields.Add(&core.RelationField{
			Name: "from", CollectionId: players.Id, MaxSelect: 1, Required: true, CascadeDelete: true,
		})
		challenges.Fields.Add(&core.RelationField{
			Name: "to", CollectionId: players.Id, MaxSelect: 1, CascadeDelete: true,
		})
		challenges.Fields.Add(&core.RelationField{
			Name: "fromUser", CollectionId: users.Id, MaxSelect: 1, Required: true, CascadeDelete: true,
		})
		challenges.Fields.Add(&core.RelationField{
			Name: "toUser", CollectionId: users.Id, MaxSelect: 1, CascadeDelete: true,
		})
		challenges.Fields.Add(&core.NumberField{Name: "initialMs", OnlyInt: true})
		challenges.Fields.Add(&core.NumberField{Name: "incrementMs", OnlyInt: true})
		challenges.Fields.Add(&core.BoolField{Name: "rated"})
		challenges.Fields.Add(&core.SelectField{
			Name: "color", MaxSelect: 1, Required: true, Values: []string{"white", "black", "random"},
		})
		challenges.Fields.Add(&core.SelectField{
			Name: "status", MaxSelect: 1, Required: true,
			Values: []string{"open", "accepted", "declined", "canceled", "expired"},
		})
		challenges.Fields.Add(&core.RelationField{Name: "game", CollectionId: games.Id, MaxSelect: 1})
		challenges.Fields.Add(&core.RelationField{Name: "rematchOf", CollectionId: games.Id, MaxSelect: 1})
		// When an open challenge expires (ms since epoch, server clock).
		challenges.Fields.Add(&core.NumberField{Name: "expiresAt", OnlyInt: true})
		challenges.Fields.Add(&core.AutodateField{Name: "created", OnCreate: true})
		challenges.Fields.Add(&core.AutodateField{Name: "updated", OnCreate: true, OnUpdate: true})
		challenges.AddIndex("idx_challenges_status", false, "status, expiresAt", "")
		if err := app.Save(challenges); err != nil {
			return err
		}

		// friends: one record per pair; a is the player with the smaller id.
		friends := core.NewBaseCollection("friends")
		both := "aUser = @request.auth.id || bUser = @request.auth.id"
		friends.ListRule = types.Pointer(both)
		friends.ViewRule = types.Pointer(both)
		for _, name := range []string{"a", "b"} {
			friends.Fields.Add(&core.RelationField{
				Name: name, CollectionId: players.Id, MaxSelect: 1, Required: true, CascadeDelete: true,
			})
		}
		for _, name := range []string{"aUser", "bUser", "requestedBy"} {
			friends.Fields.Add(&core.RelationField{
				Name: name, CollectionId: users.Id, MaxSelect: 1, Required: true, CascadeDelete: true,
			})
		}
		friends.Fields.Add(&core.SelectField{
			Name: "status", MaxSelect: 1, Required: true, Values: []string{"pending", "accepted"},
		})
		friends.Fields.Add(&core.AutodateField{Name: "created", OnCreate: true})
		friends.Fields.Add(&core.AutodateField{Name: "updated", OnCreate: true, OnUpdate: true})
		friends.AddIndex("idx_friends_pair", true, "a, b", "")
		return app.Save(friends)
	}, func(app core.App) error {
		for _, name := range []string{"friends", "challenges", "games", "players"} {
			c, err := app.FindCollectionByNameOrId(name)
			if err != nil {
				continue
			}
			if err := app.Delete(c); err != nil {
				return err
			}
		}
		return nil
	})
}
