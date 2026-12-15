package api

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"log/slog"
	"net/http"
	"regexp"
	"runtime"
	"runtime/debug"
	"strings"
	"time"

	"github.com/huangyingting/voxbar/server/internal/metrics"
)

// Every request gets a request ID (returned as X-Request-ID and in error
// bodies) and a trace ID (from the app's W3C traceparent, so one user
// operation can be followed across retries), one structured log line saying
// what it did, and its count and duration in /metrics. Bodies, emails and
// IP addresses are never logged.

type traceKey struct{}

// trace is what one request did; the handlers fill it in.
type trace struct {
	RequestID string
	TraceID   string
	// Client is the app's X-VoxBar-Client ("voxbar/1.4.57 (macos 15.1; arm64; zh)").
	Client  string
	Account string

	// AI requests: what was asked of which model, and how it went.
	Feature      string
	Provider     string
	Model        string
	InputTokens  int64
	OutputTokens int64
	UpstreamMs   int64
	FirstTokenMs int64
	UpstreamErr  string

	// ErrorCode is the code of the error the request answered with.
	ErrorCode string
}

// traceOf is the request's trace (an empty one outside the middleware).
func traceOf(r *http.Request) *trace {
	if t, ok := r.Context().Value(traceKey{}).(*trace); ok {
		return t
	}
	return &trace{}
}

var (
	requestIDPattern   = regexp.MustCompile(`^[A-Za-z0-9._-]{8,64}$`)
	traceparentPattern = regexp.MustCompile(`^[0-9a-f]{2}-([0-9a-f]{32})-[0-9a-f]{16}-[0-9a-f]{2}$`)
)

func randomHex(bytes int) string {
	b := make([]byte, bytes)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// traceID is the trace of a W3C traceparent header, or a new one.
func traceID(header string) string {
	if m := traceparentPattern.FindStringSubmatch(strings.TrimSpace(header)); m != nil &&
		m[1] != strings.Repeat("0", 32) {
		return m[1]
	}
	return randomHex(16)
}

// clientLabel keeps a printable, bounded X-VoxBar-Client.
func clientLabel(header string) string {
	header = strings.Map(func(r rune) rune {
		if r < 0x20 || r > 0x7e {
			return -1
		}
		return r
	}, header)
	if len(header) > 100 {
		header = header[:100]
	}
	return header
}

// serverMetrics are what /metrics reports.
type serverMetrics struct {
	registry    *metrics.Registry
	requests    *metrics.CounterVec   // route, status, code
	duration    *metrics.HistogramVec // route
	inflight    *metrics.GaugeVec
	panics      *metrics.CounterVec
	aiRequests  *metrics.CounterVec   // feature, model, outcome
	aiTokens    *metrics.CounterVec   // feature, model, direction
	aiUpstream  *metrics.HistogramVec // model
	aiFirstByte *metrics.HistogramVec // model
	webhooks    *metrics.CounterVec   // type, outcome
}

func newServerMetrics(version string) *serverMetrics {
	r := metrics.NewRegistry()
	m := &serverMetrics{
		registry: r,
		requests: r.NewCounter("voxbar_http_requests_total",
			"HTTP requests by route, status and error code.", "route", "status", "code"),
		duration: r.NewHistogram("voxbar_http_request_duration_seconds",
			"HTTP request duration by route.", metrics.LatencyBuckets, "route"),
		inflight: r.NewGauge("voxbar_http_requests_in_flight", "Requests being served (AI streams included)."),
		panics:   r.NewCounter("voxbar_panics_total", "Handler panics recovered."),
		aiRequests: r.NewCounter("voxbar_ai_requests_total",
			"AI requests admitted, by feature, model and outcome (ok or the error code).", "feature", "model", "outcome"),
		aiTokens: r.NewCounter("voxbar_ai_tokens_total",
			"AI tokens by feature, model and direction (input or output).", "feature", "model", "direction"),
		aiUpstream: r.NewHistogram("voxbar_ai_upstream_seconds",
			"Time the model took to answer, by model.", metrics.LatencyBuckets, "model"),
		aiFirstByte: r.NewHistogram("voxbar_ai_first_token_seconds",
			"Time to the first streamed token, by model.", metrics.LatencyBuckets, "model"),
		webhooks: r.NewCounter("voxbar_stripe_webhooks_total",
			"Stripe webhook deliveries by event type and outcome.", "type", "outcome"),
	}
	r.NewGauge("voxbar_build_info", "The running build.", "version", "go").Set(1, version, runtime.Version())
	return m
}

// quiet routes are polled by load balancers and scrapers: counted, not logged.
var quietRoutes = map[string]bool{"GET /healthz": true, "GET /readyz": true, "GET /metrics": true}

// observe wraps the API: IDs, the trace, the log line, metrics, and turning
// a panic into a 500.
func (s *Server) observe(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		t := &trace{
			RequestID: r.Header.Get("X-Request-ID"),
			TraceID:   traceID(r.Header.Get("traceparent")),
			Client:    clientLabel(r.Header.Get("X-VoxBar-Client")),
		}
		if !requestIDPattern.MatchString(t.RequestID) {
			t.RequestID = randomHex(8)
		}
		w.Header().Set("X-Request-ID", t.RequestID)
		sw := &statusWriter{ResponseWriter: w, status: http.StatusOK, trace: t}
		r = r.WithContext(context.WithValue(r.Context(), traceKey{}, t))
		s.metrics.inflight.Add(1)
		defer func() {
			s.metrics.inflight.Add(-1)
			if p := recover(); p != nil {
				s.metrics.panics.Inc()
				if s.Log != nil {
					s.Log.Error("panic", "request_id", t.RequestID, "panic", p, "stack", string(debug.Stack()))
				}
				if !sw.wrote {
					writeError(sw, http.StatusInternalServerError, "internal", "Something went wrong.")
				}
			}
			s.finish(r, sw, t, time.Since(start))
		}()
		next.ServeHTTP(sw, r)
	})
}

// finish records the request in the metrics and the log.
func (s *Server) finish(r *http.Request, sw *statusWriter, t *trace, elapsed time.Duration) {
	route := r.Pattern
	if route == "" {
		route = "other"
	}
	status := sw.status
	m := s.metrics
	m.requests.Inc(route, itoa(status), t.ErrorCode)
	m.duration.Observe(elapsed.Seconds(), route)
	if t.Feature != "" && t.Model != "" {
		outcome := t.ErrorCode
		if outcome == "" {
			outcome = "ok"
		}
		m.aiRequests.Inc(t.Feature, t.Model, outcome)
		m.aiTokens.Add(float64(t.InputTokens), t.Feature, t.Model, "input")
		m.aiTokens.Add(float64(t.OutputTokens), t.Feature, t.Model, "output")
		if t.UpstreamMs > 0 {
			m.aiUpstream.Observe(float64(t.UpstreamMs)/1000, t.Model)
		}
		if t.FirstTokenMs > 0 {
			m.aiFirstByte.Observe(float64(t.FirstTokenMs)/1000, t.Model)
		}
	}
	if s.Log == nil || (quietRoutes[route] && status < 400) {
		return
	}
	attrs := []any{
		"request_id", t.RequestID, "trace_id", t.TraceID,
		"route", route, "status", status, "ms", elapsed.Milliseconds(),
	}
	add := func(key, v string) {
		if v != "" {
			attrs = append(attrs, key, v)
		}
	}
	add("account", t.Account)
	add("client", t.Client)
	add("feature", t.Feature)
	add("provider", t.Provider)
	add("model", t.Model)
	if t.InputTokens > 0 || t.OutputTokens > 0 {
		attrs = append(attrs, "input_tokens", t.InputTokens, "output_tokens", t.OutputTokens)
	}
	if t.UpstreamMs > 0 {
		attrs = append(attrs, "upstream_ms", t.UpstreamMs)
	}
	if t.FirstTokenMs > 0 {
		attrs = append(attrs, "first_token_ms", t.FirstTokenMs)
	}
	add("error", t.ErrorCode)
	add("upstream_error", t.UpstreamErr)
	// The model provider failing is a warning (theirs); other 5xx are ours.
	level := slog.LevelInfo
	switch {
	case t.ErrorCode == "upstream_error" || t.ErrorCode == "bad_reply" || status == http.StatusTooManyRequests:
		level = slog.LevelWarn
	case status >= 500:
		level = slog.LevelError
	}
	s.Log.Log(r.Context(), level, "request", attrs...)
}

// msSince is the milliseconds since [t], at least 1 (it was measured).
func msSince(t time.Time) int64 {
	return max(1, time.Since(t).Milliseconds())
}

func itoa(n int) string {
	if n >= 100 && n < 1000 {
		return string([]byte{byte('0' + n/100), byte('0' + n/10%10), byte('0' + n%10)})
	}
	return "other"
}

// metricsHandler serves /metrics to whoever holds VOXBAR_METRICS_TOKEN; it
// doesn't exist without one.
func (s *Server) metricsHandler(w http.ResponseWriter, r *http.Request) {
	want := s.Config.MetricsToken
	got, _ := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	if want == "" {
		http.NotFound(w, r)
		return
	}
	if subtle.ConstantTimeCompare([]byte(strings.TrimSpace(got)), []byte(want)) != 1 {
		writeError(w, http.StatusUnauthorized, "unauthorized", "A metrics token is needed.")
		return
	}
	w.Header().Set("Content-Type", "text/plain; version=0.0.4")
	s.metrics.registry.Write(w)
}

// ready answers whether the server can serve: the store answers.
func (s *Server) ready(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	if err := s.Store.Ping(ctx); err != nil {
		traceOf(r).UpstreamErr = err.Error()
		writeError(w, http.StatusServiceUnavailable, "not_ready", "The database is not answering.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "ready", "version": s.Version})
}
