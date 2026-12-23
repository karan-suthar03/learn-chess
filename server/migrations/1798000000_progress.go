// Package migrations sets up the server's collections and settings. PocketBase
// runs pending migrations by itself when the server starts.
package migrations

import (
	"github.com/pocketbase/pocketbase/core"
	m "github.com/pocketbase/pocketbase/migrations"
	"github.com/pocketbase/pocketbase/tools/types"
)

func init() {
	m.Register(func(app core.App) error {
		users, err := app.FindCollectionByNameOrId("users")
		if err != nil {
			return err
		}

		// Sign-up is open to anyone (the default createRule ""), with an
		// email and a password of at least 8 characters.
		if f, ok := users.Fields.GetByName("password").(*core.PasswordField); ok {
			f.Min = 8
		}
		users.PasswordAuth.Enabled = true
		users.PasswordAuth.IdentityFields = []string{"email"}
		// Sessions last 90 days; the app refreshes them when it opens.
		users.AuthToken.Duration = 90 * 24 * 60 * 60
		if err := app.Save(users); err != nil {
			return err
		}

		progress := core.NewBaseCollection("progress")
		owner := "user = @request.auth.id"
		progress.ListRule = types.Pointer(owner)
		progress.ViewRule = types.Pointer(owner)
		progress.CreateRule = types.Pointer(`@request.auth.id != "" && user = @request.auth.id`)
		progress.UpdateRule = types.Pointer(owner + ` && (@request.body.user:isset = false || @request.body.user = @request.auth.id)`)
		progress.DeleteRule = types.Pointer(owner)

		progress.Fields.Add(&core.RelationField{
			Name:          "user",
			CollectionId:  users.Id,
			MaxSelect:     1,
			Required:      true,
			CascadeDelete: true, // deleting an account deletes its progress
		})
		progress.Fields.Add(&core.JSONField{
			Name:    "data",
			MaxSize: 8 << 20,
		})
		progress.Fields.Add(&core.NumberField{
			Name:    "rev",
			OnlyInt: true,
			Min:     types.Pointer(1.0),
		})
		progress.Fields.Add(&core.AutodateField{Name: "created", OnCreate: true})
		progress.Fields.Add(&core.AutodateField{Name: "updated", OnCreate: true, OnUpdate: true})
		progress.AddIndex("idx_progress_user", true, "user", "")
		if err := app.Save(progress); err != nil {
			return err
		}

		s := app.Settings()
		s.Meta.AppName = "Learn Chess"
		// Public sign-ups: slow down password guessing and sign-up floods.
		s.RateLimits.Enabled = true
		// The server sits behind Cloudflare or Caddy; use the real client IP
		// for rate limits.
		s.TrustedProxy.Headers = []string{"CF-Connecting-IP", "X-Forwarded-For"}
		// A copy of the database every night at 03:00 (server time), last 7
		// kept, in the data folder's backups/ folder.
		s.Backups.Cron = "0 3 * * *"
		s.Backups.CronMaxKeep = 7
		return app.Save(s)
	}, func(app core.App) error {
		c, err := app.FindCollectionByNameOrId("progress")
		if err != nil {
			return nil
		}
		return app.Delete(c)
	})
}
