package admin

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"

	"github.com/huangyingting/voxbar/server/internal/store"
)

// Usage lists the operator commands.
const Usage = `voxbar-server                     serve the API
voxbar-server feedback [-n 20]    the newest problem reports
voxbar-server feedback show REF   one report in full (FB-1A2B3C4D or its ID)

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
	}
	return fmt.Errorf("unknown command %q\n\n%s", args[0], Usage)
}
