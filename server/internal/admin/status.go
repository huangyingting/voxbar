package admin

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"regexp"

	"github.com/huangyingting/voxbar/server/internal/store"
)

var dotted = regexp.MustCompile(`^\d+(\.\d+)*$`)

// Status runs `status`, `status set …` and `status clear`: the notice and
// minimum app version every app is told (GET /v1/status; servers pick a
// change up within seconds).
func Status(ctx context.Context, st store.Store, w io.Writer, args []string) error {
	if len(args) == 0 {
		cur, err := st.ServiceStatus(ctx)
		if err != nil {
			return err
		}
		if cur.NoticeEN == "" && cur.NoticeZH == "" && cur.MinAppVersion == "" {
			fmt.Fprintln(w, "No notice, no minimum app version.")
			return nil
		}
		if cur.NoticeEN != "" || cur.NoticeZH != "" {
			fmt.Fprintf(w, "Notice (%s):\n  en: %s\n  zh: %s\n", cur.NoticeLevel, cur.NoticeEN, cur.NoticeZH)
		}
		if cur.MinAppVersion != "" {
			fmt.Fprintf(w, "Minimum app version: %s\n", cur.MinAppVersion)
		}
		fmt.Fprintf(w, "Updated: %s\n", cur.UpdatedAt.UTC().Format("2006-01-02 15:04 MST"))
		return nil
	}
	switch args[0] {
	case "clear":
		if err := st.SetServiceStatus(ctx, store.ServiceStatus{}); err != nil {
			return err
		}
		fmt.Fprintln(w, "Cleared: no notice, no minimum app version.")
		return nil
	case "set":
		cur, err := st.ServiceStatus(ctx)
		if err != nil {
			return err
		}
		fs := flag.NewFlagSet("status set", flag.ContinueOnError)
		fs.SetOutput(w)
		level := fs.String("level", "", `"info" or "warning"`)
		en := fs.String("en", cur.NoticeEN, "the notice in English")
		zh := fs.String("zh", cur.NoticeZH, "the notice in Chinese")
		minVersion := fs.String("min-version", cur.MinAppVersion, `oldest app served, e.g. 1.6.0 ("" for none)`)
		noNotice := fs.Bool("no-notice", false, "remove the notice, keep the minimum version")
		if err := fs.Parse(args[1:]); err != nil {
			return err
		}
		next := store.ServiceStatus{NoticeLevel: *level, NoticeEN: *en, NoticeZH: *zh, MinAppVersion: *minVersion}
		if next.NoticeLevel == "" {
			next.NoticeLevel = cur.NoticeLevel
		}
		if *noNotice {
			next.NoticeLevel, next.NoticeEN, next.NoticeZH = "", "", ""
		}
		if next.NoticeEN != "" || next.NoticeZH != "" {
			if next.NoticeLevel == "" {
				next.NoticeLevel = "info"
			}
			if next.NoticeLevel != "info" && next.NoticeLevel != "warning" {
				return fmt.Errorf("level %q: use info or warning", next.NoticeLevel)
			}
		}
		if next.MinAppVersion != "" && !dotted.MatchString(next.MinAppVersion) {
			return fmt.Errorf("min-version %q: use dotted numbers, e.g. 1.6.0", next.MinAppVersion)
		}
		if err := st.SetServiceStatus(ctx, next); err != nil {
			return err
		}
		return Status(ctx, st, w, nil)
	}
	return errors.New("usage: voxbar-server status [set -level warning -en … -zh … -min-version 1.6.0 | set -no-notice | clear]")
}
