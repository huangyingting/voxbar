package api

import (
	"encoding/json"
	"math"
	"net/http"
	"regexp"
	"time"

	"github.com/huangyingting/voxbar/server/internal/store"
)

// TelemetryCounters are the counters an app may send (anything else is
// refused, so nothing unexpected is ever stored).
var TelemetryCounters = map[string]bool{
	"launches":             true,
	"recordings_started":   true,
	"recordings_completed": true,
	"recordings_failed":    true,
	"recorded_minutes":     true,
	"imports":              true,
	"segments_ok":          true,
	"segments_empty":       true,
	"segments_failed":      true,
	"crashes":              true,
	"native_crashes":       true,
	"ui_stalls":            true,
}

var (
	telemetryInstance = regexp.MustCompile(`^[0-9a-f-]{16,64}$`)
	telemetryDate     = regexp.MustCompile(`^\d{4}-\d{2}-\d{2}$`)
	telemetryLabel    = regexp.MustCompile(`^[A-Za-z0-9._+-]{0,40}$`)
	telemetryOp       = regexp.MustCompile(`^[a-z0-9._ /-]{1,60}$`)
	telemetryCode     = regexp.MustCompile(`^[a-z0-9_]{1,40}$`)
)

const maxTelemetryCount = 10_000_000

// validTelemetry checks a report has only known, bounded fields.
func validTelemetry(t store.Telemetry) bool {
	if !telemetryInstance.MatchString(t.Install) ||
		!telemetryDate.MatchString(t.PeriodStart) || !telemetryDate.MatchString(t.PeriodEnd) {
		return false
	}
	for _, label := range []string{t.App, t.Platform, t.OS, t.Arch, t.Lang, t.Preset} {
		if !telemetryLabel.MatchString(label) {
			return false
		}
	}
	if t.App == "" || t.Platform == "" {
		return false
	}
	for k, v := range t.Counters {
		if !TelemetryCounters[k] || v < 0 || v > maxTelemetryCount {
			return false
		}
	}
	if len(t.RTF) > 20 || len(t.Ops) > 100 || len(t.Errors) > 40 {
		return false
	}
	for k, v := range t.RTF {
		if !telemetryLabel.MatchString(k) || k == "" || math.IsNaN(v) || v < 0 || v > 100 {
			return false
		}
	}
	for k, v := range t.Ops {
		if !telemetryOp.MatchString(k) || v.OK < 0 || v.Failed < 0 || v.OK > maxTelemetryCount || v.Failed > maxTelemetryCount {
			return false
		}
	}
	for k, v := range t.Errors {
		if !telemetryCode.MatchString(k) || v < 0 || v > maxTelemetryCount {
			return false
		}
	}
	return true
}

// telemetry keeps an opted-in app's anonymous weekly statistics.
func (s *Server) telemetry(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, 64<<10)
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	var t store.Telemetry
	if err := dec.Decode(&t); err != nil || !validTelemetry(t) {
		writeError(w, http.StatusBadRequest, "bad_request", "These statistics are not in the expected form.")
		return
	}
	if err := s.Store.AddTelemetry(r.Context(), t); err != nil {
		traceOf(r).UpstreamErr = err.Error()
		writeError(w, http.StatusInternalServerError, "internal", "Something went wrong.")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// limitTelemetry allows a few reports per IP an hour.
func (s *Server) limitTelemetry(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !s.telemetryLimit.allow(s.clientIP(r), s.now()) {
			writeError(w, http.StatusTooManyRequests, "rate_limited", "Too many reports.")
			return
		}
		next(w, r)
	}
}

func newTelemetryLimiter() *limiter { return newLimiter(20, time.Hour) }
