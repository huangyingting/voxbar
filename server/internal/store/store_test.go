package store

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"
)

// Every Store behaves the same. Postgres runs when VOXBAR_TEST_DATABASE_URL
// points at an empty database.
func stores(t *testing.T) map[string]Store {
	t.Helper()
	all := map[string]Store{"memory": NewMemory()}
	if url := os.Getenv("VOXBAR_TEST_DATABASE_URL"); url != "" {
		pg, err := OpenPostgres(t.Context(), url)
		if err != nil {
			t.Fatal(err)
		}
		ctx := context.Background()
		if _, err := pg.pool.Exec(ctx, `TRUNCATE accounts CASCADE`); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(pg.Close)
		all["postgres"] = pg
	}
	return all
}

func TestStores(t *testing.T) {
	for name, st := range stores(t) {
		t.Run(name, func(t *testing.T) {
			ctx := t.Context()
			a, err := st.CreateAccount(ctx, "ada@example.com", "hash")
			if err != nil || a.Plan != "free" {
				t.Fatalf("create: %+v %v", a, err)
			}
			if _, err := st.CreateAccount(ctx, "ada@example.com", "x"); !errors.Is(err, ErrEmailTaken) {
				t.Fatalf("duplicate: %v", err)
			}
			if got, err := st.AccountByEmail(ctx, "ada@example.com"); err != nil || got.ID != a.ID {
				t.Fatalf("by email: %+v %v", got, err)
			}
			if _, err := st.AccountByID(ctx, "nope"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("missing: %v", err)
			}

			if err := st.SetStripeCustomer(ctx, a.ID, "cus_1"); err != nil {
				t.Fatal(err)
			}
			end := time.Now().Add(time.Hour).UTC().Truncate(time.Second)
			if err := st.SetPlan(ctx, a.ID, "pro", &end); err != nil {
				t.Fatal(err)
			}
			got, err := st.AccountByStripeCustomer(ctx, "cus_1")
			if err != nil || got.Plan != "pro" || !got.PlanExpiresAt.Equal(end) {
				t.Fatalf("by customer: %+v %v", got, err)
			}
			if got.EffectivePlan(end.Add(time.Minute)) != "free" {
				t.Fatal("lapsed plan still in force")
			}

			if err := st.SaveRefreshToken(ctx, "h1", a.ID, time.Now().Add(time.Hour)); err != nil {
				t.Fatal(err)
			}
			if err := st.SaveRefreshToken(ctx, "old", a.ID, time.Now().Add(-time.Hour)); err != nil {
				t.Fatal(err)
			}
			if id, err := st.ConsumeRefreshToken(ctx, "h1"); err != nil || id != a.ID {
				t.Fatalf("consume: %q %v", id, err)
			}
			if _, err := st.ConsumeRefreshToken(ctx, "h1"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("consumed twice: %v", err)
			}
			if _, err := st.ConsumeRefreshToken(ctx, "old"); !errors.Is(err, ErrNotFound) {
				t.Fatalf("expired token: %v", err)
			}

			for _, f := range []string{"summary", "summary", "ask"} {
				if err := st.AddUsage(ctx, a.ID, "2026-12", f, 100, 10); err != nil {
					t.Fatal(err)
				}
			}
			_ = st.AddUsage(ctx, a.ID, "2026-11", "summary", 999, 999)
			u, err := st.Usage(ctx, a.ID, "2026-12")
			if err != nil || u.Tokens() != 330 || u.Requests != 3 || u.ByFeature["summary"] != 220 {
				t.Fatalf("usage: %+v %v", u, err)
			}

			if err := st.DeleteAccount(ctx, a.ID); err != nil {
				t.Fatal(err)
			}
			if u, _ := st.Usage(ctx, a.ID, "2026-12"); u.Tokens() != 0 {
				t.Fatal("usage survived account deletion")
			}
			if _, err := st.AccountByEmail(ctx, "ada@example.com"); !errors.Is(err, ErrNotFound) {
				t.Fatal("account survived deletion")
			}
		})
	}
}
