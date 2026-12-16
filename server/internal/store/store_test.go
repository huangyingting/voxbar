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
		if _, err := pg.pool.Exec(ctx, `TRUNCATE accounts, telemetry, service_status CASCADE`); err != nil {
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

			stats, err := st.AccountStats(ctx, "2026-12", time.Now().Add(-time.Hour), time.Now())
			if err != nil || stats.Accounts != 1 || stats.NewAccounts != 1 || stats.Plans["pro"] != 1 ||
				stats.Active != 1 || stats.Features["summary"].Requests != 2 || stats.Features["ask"].InputTokens != 100 {
				t.Fatalf("account stats: %+v %v", stats, err)
			}
			if later, _ := st.AccountStats(ctx, "2026-12", time.Now(), end.Add(time.Hour)); later.Plans["free"] != 1 || later.NewAccounts != 0 {
				t.Fatalf("lapsed plan: %+v", later)
			}

			if err := st.Ping(ctx); err != nil {
				t.Fatalf("ping: %v", err)
			}
			for _, f := range []Feedback{
				{ID: "aaaa0000feed0001", Message: "signed out", Contact: "x@example.com"},
				{ID: "aaaa0000feed0002", AccountID: a.ID, Message: "signed in", Report: "report", Client: "voxbar/1"},
			} {
				if err := st.AddFeedback(ctx, f); err != nil {
					t.Fatal(err)
				}
				time.Sleep(2 * time.Millisecond)
			}
			list, err := st.ListFeedback(ctx, 10)
			if err != nil || len(list) != 2 || list[0].Message != "signed in" || list[0].Report != "report" ||
				list[1].AccountID != "" || list[1].CreatedAt.IsZero() {
				t.Fatalf("list: %+v %v", list, err)
			}
			if f, err := st.FeedbackByRef(ctx, "FB-AAAA0000FEED0002"); err != nil || f.Client != "voxbar/1" {
				t.Fatalf("by ref: %+v %v", f, err)
			}
			if _, err := st.FeedbackByRef(ctx, "aaaa0000"); !errors.Is(err, ErrAmbiguous) {
				t.Fatalf("ambiguous: %v", err)
			}

			report := Telemetry{
				Install: "7c9e6679742540de", PeriodStart: "2026-12-08", PeriodEnd: "2026-12-15",
				App: "1.4.57", Platform: "linux", Counters: map[string]int64{"imports": 1},
				Ops: map[string]OpCount{"models/download": {OK: 1, Failed: 2}},
			}
			if err := st.AddTelemetry(ctx, report); err != nil {
				t.Fatal(err)
			}
			report.Counters = map[string]int64{"imports": 3}
			if err := st.AddTelemetry(ctx, report); err != nil {
				t.Fatal(err)
			}
			reports, err := st.TelemetrySince(ctx, time.Now().Add(-time.Hour))
			if err != nil || len(reports) != 1 || reports[0].Counters["imports"] != 3 ||
				reports[0].Ops["models/download"].Failed != 2 || reports[0].ReceivedAt.IsZero() {
				t.Fatalf("telemetry: %+v %v", reports, err)
			}
			if later, _ := st.TelemetrySince(ctx, time.Now().Add(time.Hour)); len(later) != 0 {
				t.Fatalf("telemetry from the future: %+v", later)
			}

			if s0, err := st.ServiceStatus(ctx); err != nil || s0.NoticeEN != "" || s0.MinAppVersion != "" {
				t.Fatalf("status before any is set: %+v %v", s0, err)
			}
			want := ServiceStatus{NoticeLevel: "warning", NoticeEN: "Slow", NoticeZH: "较慢", MinAppVersion: "1.6.0"}
			if err := st.SetServiceStatus(ctx, want); err != nil {
				t.Fatal(err)
			}
			if got, _ := st.ServiceStatus(ctx); got.NoticeZH != "较慢" || got.MinAppVersion != "1.6.0" || got.UpdatedAt.IsZero() {
				t.Fatalf("status: %+v", got)
			}
			if err := st.SetServiceStatus(ctx, ServiceStatus{}); err != nil {
				t.Fatal(err)
			}
			if got, _ := st.ServiceStatus(ctx); got.NoticeEN != "" || got.MinAppVersion != "" {
				t.Fatalf("cleared status: %+v", got)
			}

			if err := st.DeleteAccount(ctx, a.ID); err != nil {
				t.Fatal(err)
			}
			if list, _ := st.ListFeedback(ctx, 10); len(list) != 1 || list[0].Message != "signed out" {
				t.Fatalf("feedback after account deletion: %+v", list)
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
