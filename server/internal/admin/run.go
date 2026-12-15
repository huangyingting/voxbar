package admin

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"time"

	"github.com/huangyingting/voxbar/server/internal/store"
)

// Usage lists the operator commands.
const Usage = `voxbar-server                     serve the API
voxbar-server feedback [-n 20]    the newest problem reports
voxbar-server feedback show REF   one report in full (FB-1A2B3C4D or its ID)
voxbar-server stats [-days 30]    what opted-in apps reported: versions, health, use

Commands read the database in VOXBAR_DATABASE_URL.`

// Run runs the operator command [args] against [st].
func Run(ctx context.Context, st store.Store, args []string, w io.Writer) error {
	if len(args) == 0 {
		return errors.New(Usage)
	}
	switch args[0] {
	case "feedback":
		if len(args) >= 2 && args[1] == "show" {
			if len(args) != 3 {
				return errors.New("usage: voxbar-server feedback show REF")
			}
			return FeedbackShow(ctx, st, w, args[2])
		}
		fs := flag.NewFlagSet("feedback", flag.ContinueOnError)
		fs.SetOutput(w)
		n := fs.Int("n", 20, "how many reports")
		if err := fs.Parse(args[1:]); err != nil {
			return err
		}
		return FeedbackList(ctx, st, w, *n)
	case "stats":
		fs := flag.NewFlagSet("stats", flag.ContinueOnError)
		fs.SetOutput(w)
		days := fs.Int("days", 30, "how many days back")
		if err := fs.Parse(args[1:]); err != nil {
			return err
		}
		return Stats(ctx, st, w, *days, time.Now())
	}
	return fmt.Errorf("unknown command %q\n\n%s", args[0], Usage)
}
