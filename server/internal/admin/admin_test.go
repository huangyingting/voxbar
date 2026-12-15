package admin

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/huangyingting/voxbar/server/internal/store"
)

func TestFeedbackCommands(t *testing.T) {
	ctx := context.Background()
	st := store.NewMemory()
	at := time.Date(2026, 12, 15, 9, 30, 0, 0, time.UTC)
	for _, f := range []store.Feedback{
		{ID: "1a2b3c4d00000000", Message: "Old report", CreatedAt: at.Add(-time.Hour)},
		{ID: "1a2b3c4e00000000", AccountID: "acct1234abcd", Client: "voxbar/1.4.57 (macos 15.1; arm64; en)",
			Contact: "ada@example.com", Message: "Summary failed\nsecond line", Report: "=== VoxBar Diagnostic Report ===",
			CreatedAt: at},
	} {
		if err := st.AddFeedback(ctx, f); err != nil {
			t.Fatal(err)
		}
	}

	var out strings.Builder
	if err := Run(ctx, st, []string{"feedback", "-n", "5"}, &out); err != nil {
		t.Fatal(err)
	}
	want := "FB-1A2B3C4E  2026-12-15 09:30  account acct1234 voxbar/1.4.57 (macos 15.1; arm64; en) +report\n" +
		"    Summary failed\n" +
		"FB-1A2B3C4D  2026-12-15 08:30  signed out   \n" +
		"    Old report\n"
	if out.String() != want {
		t.Fatalf("list:\n%q\nwant:\n%q", out.String(), want)
	}

	out.Reset()
	if err := Run(ctx, st, []string{"feedback", "show", "fb-1a2b3c4e"}, &out); err != nil {
		t.Fatal(err)
	}
	for _, s := range []string{"Contact:   ada@example.com", "Summary failed\nsecond line", "=== VoxBar Diagnostic Report ==="} {
		if !strings.Contains(out.String(), s) {
			t.Fatalf("show lacks %q:\n%s", s, out.String())
		}
	}
	if err := Run(ctx, st, []string{"feedback", "show", "FB-1A2B3C"}, &out); !errors.Is(err, store.ErrAmbiguous) {
		t.Fatalf("ambiguous: %v", err)
	}
	if err := Run(ctx, st, []string{"nope"}, &out); err == nil || !strings.Contains(err.Error(), "voxbar-server feedback") {
		t.Fatalf("usage: %v", err)
	}
}

func TestStatsSummarizeWhatAppsReported(t *testing.T) {
	ctx := context.Background()
	st := store.NewMemory()
	now := time.Date(2026, 12, 15, 12, 0, 0, 0, time.UTC)
	st.Now = func() time.Time { return now }
	for _, r := range []store.Telemetry{
		{Install: "aaaaaaaaaaaaaaaa", PeriodStart: "2026-12-01", App: "1.4.55", Platform: "windows",
			Counters: map[string]int64{"recordings_started": 2, "crashes": 1}},
		{Install: "aaaaaaaaaaaaaaaa", PeriodStart: "2026-12-08", App: "1.4.57", Platform: "windows",
			Counters: map[string]int64{"recordings_started": 8, "recordings_failed": 1, "recorded_minutes": 120,
				"segments_ok": 90, "segments_failed": 10},
			RTF: map[string]float64{"sensevoice-small-int8": 0.1},
			Ops: map[string]store.OpCount{"cloud-ai/run notes": {OK: 7, Failed: 1}}},
		{Install: "bbbbbbbbbbbbbbbb", PeriodStart: "2026-12-08", App: "1.4.57", Platform: "macos",
			Counters: map[string]int64{"recordings_started": 10, "recorded_minutes": 60},
			RTF:      map[string]float64{"sensevoice-small-int8": 0.06},
			Ops:      map[string]store.OpCount{"cloud-ai/run notes": {OK: 2}, "models/download": {OK: 1, Failed: 1}},
			Errors:   map[string]int64{"upstream_error": 1}},
	} {
		if err := st.AddTelemetry(ctx, r); err != nil {
			t.Fatal(err)
		}
	}
	acct, _ := st.CreateAccount(ctx, "ada@example.com", "hash")
	_ = st.AddUsage(ctx, acct.ID, "2026-12", "summary", 1000, 200)
	var out strings.Builder
	if err := Stats(ctx, st, &out, 30, now); err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{
		"Accounts: 1 (1 new in 30 days)",
		"Plans: free 1",
		"Used AI in 2026-12: 1 accounts",
		"summary            1 requests        1000 in        200 out tokens",
		"Installs: 2 (3 reports)",
		"Versions: 1.4.57 2",
		"Platforms: macos 1, windows 1",
		"Crash-free installs: 50.0%",
		"Recordings: 20 started, 5.0% failed, 3.0 hours",
		"Transcribed segments: 100, 10.0% failed, 0.0% empty",
		"sensevoice-small-int8 0.08;",
		"cloud-ai/run notes                   10  10.0% failed",
		"Errors: upstream_error 1",
	} {
		if !strings.Contains(out.String(), want) {
			t.Fatalf("stats lack %q:\n%s", want, out.String())
		}
	}
}

func TestStatusCommands(t *testing.T) {
	ctx := context.Background()
	st := store.NewMemory()
	run := func(args ...string) (string, error) {
		var out strings.Builder
		err := Run(ctx, st, append([]string{"status"}, args...), &out)
		return out.String(), err
	}

	if out, _ := run(); !strings.Contains(out, "No notice") {
		t.Fatalf("empty: %q", out)
	}
	if _, err := run("set", "-level", "warning", "-en", "AI notes are slow.", "-zh", "AI 纪要较慢。", "-min-version", "1.6.0"); err != nil {
		t.Fatal(err)
	}
	got, _ := st.ServiceStatus(ctx)
	if got.NoticeLevel != "warning" || got.NoticeZH != "AI 纪要较慢。" || got.MinAppVersion != "1.6.0" {
		t.Fatalf("set: %+v", got)
	}
	// Removing the notice keeps the minimum version.
	if _, err := run("set", "-no-notice"); err != nil {
		t.Fatal(err)
	}
	if got, _ := st.ServiceStatus(ctx); got.NoticeEN != "" || got.MinAppVersion != "1.6.0" {
		t.Fatalf("no notice: %+v", got)
	}
	if out, _ := run(); !strings.Contains(out, "Minimum app version: 1.6.0") {
		t.Fatalf("show: %q", out)
	}
	for _, bad := range [][]string{
		{"set", "-level", "urgent", "-en", "x"},
		{"set", "-min-version", "v1.6"},
		{"bogus"},
	} {
		if _, err := run(bad...); err == nil {
			t.Fatalf("%v accepted", bad)
		}
	}
	if _, err := run("clear"); err != nil {
		t.Fatal(err)
	}
	if got, _ := st.ServiceStatus(ctx); got.MinAppVersion != "" {
		t.Fatalf("clear: %+v", got)
	}
}
