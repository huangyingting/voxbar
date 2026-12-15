package admin

import (
	"context"
	"fmt"
	"io"
	"sort"
	"time"

	"github.com/huangyingting/voxbar/server/internal/store"
)

// Stats prints how VoxBar Cloud is used (accounts, plans, this month's AI
// use per feature) and what the opted-in apps reported over the last
// [days]: who reports (versions, platforms), how healthy it is
// (crash-free installs, failed recordings and transcriptions, speed per
// model) and what is used (operations and their failures, error codes).
func Stats(ctx context.Context, st store.Store, w io.Writer, days int, now time.Time) error {
	if err := accountStats(ctx, st, w, days, now); err != nil {
		return err
	}
	fmt.Fprintln(w)
	reports, err := st.TelemetrySince(ctx, now.AddDate(0, 0, -days))
	if err != nil {
		return err
	}
	fmt.Fprintf(w, "App statistics, last %d days (opted-in installs only)\n", days)
	if len(reports) == 0 {
		fmt.Fprintln(w, "  No reports.")
		return nil
	}
	// Per install: its latest report's version and platform, and whether
	// it crashed at all.
	type install struct {
		latest  store.Telemetry
		crashed bool
	}
	installs := map[string]*install{}
	counters := map[string]int64{}
	rtfSum := map[string]float64{}
	rtfN := map[string]int{}
	ops := map[string]store.OpCount{}
	errors := map[string]int64{}
	for _, r := range reports {
		in := installs[r.Install]
		if in == nil {
			in = &install{latest: r}
			installs[r.Install] = in
		} else if r.PeriodStart > in.latest.PeriodStart {
			in.latest = r
		}
		if r.Counters["crashes"]+r.Counters["native_crashes"] > 0 {
			in.crashed = true
		}
		for k, v := range r.Counters {
			counters[k] += v
		}
		for k, v := range r.RTF {
			rtfSum[k] += v
			rtfN[k]++
		}
		for k, v := range r.Ops {
			c := ops[k]
			c.OK += v.OK
			c.Failed += v.Failed
			ops[k] = c
		}
		for k, v := range r.Errors {
			errors[k] += v
		}
	}
	versions := map[string]int64{}
	platforms := map[string]int64{}
	crashFree := 0
	for _, in := range installs {
		versions[in.latest.App]++
		platforms[in.latest.Platform]++
		if !in.crashed {
			crashFree++
		}
	}
	fmt.Fprintf(w, "  Installs: %d (%d reports)\n", len(installs), len(reports))
	fmt.Fprintf(w, "  Versions: %s\n", top(versions, 8))
	fmt.Fprintf(w, "  Platforms: %s\n", top(platforms, 8))
	fmt.Fprintf(w, "\nHealth\n")
	fmt.Fprintf(w, "  Crash-free installs: %s\n", pct(int64(crashFree), int64(len(installs))))
	fmt.Fprintf(w, "  Recordings: %d started, %s failed, %.1f hours\n",
		counters["recordings_started"], pct(counters["recordings_failed"], counters["recordings_started"]),
		float64(counters["recorded_minutes"])/60)
	segments := counters["segments_ok"] + counters["segments_empty"] + counters["segments_failed"]
	fmt.Fprintf(w, "  Transcribed segments: %d, %s failed, %s empty\n",
		segments, pct(counters["segments_failed"], segments), pct(counters["segments_empty"], segments))
	fmt.Fprintf(w, "  UI stalls: %d, crashes: %d (native %d)\n",
		counters["ui_stalls"], counters["crashes"]+counters["native_crashes"], counters["native_crashes"])
	if len(rtfSum) > 0 {
		fmt.Fprintf(w, "  Decode real-time factor:")
		for _, k := range sortedKeys(rtfSum) {
			fmt.Fprintf(w, " %s %.2f;", k, rtfSum[k]/float64(rtfN[k]))
		}
		fmt.Fprintln(w)
	}
	if len(ops) > 0 {
		fmt.Fprintf(w, "\nOperations (most used)\n")
		names := make([]string, 0, len(ops))
		for k := range ops {
			names = append(names, k)
		}
		sort.Slice(names, func(i, j int) bool {
			a, b := ops[names[i]], ops[names[j]]
			if a.OK+a.Failed != b.OK+b.Failed {
				return a.OK+a.Failed > b.OK+b.Failed
			}
			return names[i] < names[j]
		})
		for _, k := range names[:min(15, len(names))] {
			c := ops[k]
			fmt.Fprintf(w, "  %-32s %6d  %s failed\n", k, c.OK+c.Failed, pct(c.Failed, c.OK+c.Failed))
		}
	}
	if len(errors) > 0 {
		fmt.Fprintf(w, "\nErrors: %s\n", top(errors, 10))
	}
	return nil
}

func accountStats(ctx context.Context, st store.Store, w io.Writer, days int, now time.Time) error {
	period := store.Period(now)
	a, err := st.AccountStats(ctx, period, now.AddDate(0, 0, -days), now)
	if err != nil {
		return err
	}
	fmt.Fprintf(w, "VoxBar Cloud\n")
	fmt.Fprintf(w, "  Accounts: %d (%d new in %d days)\n", a.Accounts, a.NewAccounts, days)
	plans := top(a.Plans, 8)
	if plans == "" {
		plans = "–"
	}
	fmt.Fprintf(w, "  Plans: %s\n", plans)
	fmt.Fprintf(w, "  Used AI in %s: %d accounts\n", period, a.Active)
	if len(a.Features) == 0 {
		return nil
	}
	names := sortedKeys(a.Features)
	sort.SliceStable(names, func(i, j int) bool {
		return a.Features[names[i]].Requests > a.Features[names[j]].Requests
	})
	var requests, in, out int64
	for _, k := range names {
		f := a.Features[k]
		requests += f.Requests
		in += f.InputTokens
		out += f.OutputTokens
		fmt.Fprintf(w, "  %-12s %7d requests %11d in %10d out tokens\n", k, f.Requests, f.InputTokens, f.OutputTokens)
	}
	fmt.Fprintf(w, "  %-12s %7d requests %11d in %10d out tokens\n", "total", requests, in, out)
	return nil
}

func pct(n, of int64) string {
	if of == 0 {
		return "–"
	}
	return fmt.Sprintf("%.1f%%", 100*float64(n)/float64(of))
}

// top renders the [n] largest counts ("1.4.57 12, 1.4.56 3").
func top(counts map[string]int64, n int) string {
	keys := make([]string, 0, len(counts))
	for k := range counts {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(i, j int) bool {
		if counts[keys[i]] != counts[keys[j]] {
			return counts[keys[i]] > counts[keys[j]]
		}
		return keys[i] < keys[j]
	})
	out := ""
	for i, k := range keys {
		if i == n {
			out += ", …"
			break
		}
		if i > 0 {
			out += ", "
		}
		out += fmt.Sprintf("%s %d", k, counts[k])
	}
	return out
}

func sortedKeys[V any](m map[string]V) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}
