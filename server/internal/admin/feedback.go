// Package admin is what operators run against VoxBar Cloud's database
// (voxbar-server feedback …, voxbar-server stats): reading problem reports
// and usage, never changing accounts.
package admin

import (
	"context"
	"fmt"
	"io"
	"strings"

	"github.com/huangyingting/voxbar/server/internal/store"
)

// FeedbackList prints the newest [n] problem reports, one line each.
func FeedbackList(ctx context.Context, st store.Store, w io.Writer, n int) error {
	list, err := st.ListFeedback(ctx, n)
	if err != nil {
		return err
	}
	if len(list) == 0 {
		fmt.Fprintln(w, "No problem reports.")
		return nil
	}
	for _, f := range list {
		who := "signed out"
		if f.AccountID != "" {
			who = "account " + f.AccountID[:min(8, len(f.AccountID))]
		}
		first, _, _ := strings.Cut(f.Message, "\n")
		if len([]rune(first)) > 80 {
			first = string([]rune(first)[:79]) + "…"
		}
		report := ""
		if f.Report != "" {
			report = " +report"
		}
		fmt.Fprintf(w, "%s  %s  %-12s %s%s\n    %s\n",
			f.Reference(), f.CreatedAt.UTC().Format("2006-01-02 15:04"), who, f.Client, report, first)
	}
	return nil
}

// FeedbackShow prints one report in full (by FB- reference or ID).
func FeedbackShow(ctx context.Context, st store.Store, w io.Writer, ref string) error {
	f, err := st.FeedbackByRef(ctx, ref)
	if err != nil {
		return fmt.Errorf("%s: %w", ref, err)
	}
	fmt.Fprintf(w, "Reference: %s (%s)\nReceived:  %s\nClient:    %s\n",
		f.Reference(), f.ID, f.CreatedAt.UTC().Format("2006-01-02 15:04:05 MST"), f.Client)
	if f.AccountID != "" {
		fmt.Fprintf(w, "Account:   %s\n", f.AccountID)
	}
	if f.Contact != "" {
		fmt.Fprintf(w, "Contact:   %s\n", f.Contact)
	}
	fmt.Fprintf(w, "\n%s\n", f.Message)
	if f.Report != "" {
		fmt.Fprintf(w, "\n%s\n", f.Report)
	}
	return nil
}
