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
