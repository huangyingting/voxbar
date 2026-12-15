package api

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/huangyingting/voxbar/server/internal/llm"
	"github.com/huangyingting/voxbar/server/internal/store"
)

// logSink collects the server's JSON log lines.
type logSink struct {
	mu  sync.Mutex
	buf bytes.Buffer
}

func (l *logSink) Write(p []byte) (int, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.buf.Write(p)
}

// lines are the log records whose msg is [msg].
func (l *logSink) lines(t *testing.T, msg string) []map[string]any {
	t.Helper()
	l.mu.Lock()
	defer l.mu.Unlock()
	var out []map[string]any
	for _, line := range strings.Split(strings.TrimSpace(l.buf.String()), "\n") {
		if line == "" {
			continue
		}
		var rec map[string]any
		if err := json.Unmarshal([]byte(line), &rec); err != nil {
			t.Fatalf("not JSON: %q", line)
		}
		if rec["msg"] == msg {
			out = append(out, rec)
		}
	}
	return out
}

func (l *logSink) raw() string {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.buf.String()
}

func observedHarness(t *testing.T) (*harness, *logSink) {
	h := newHarness(t)
	sink := &logSink{}
	h.srv.Log = slog.New(slog.NewJSONHandler(sink, nil))
	return h, sink
}

// send makes a request with headers and returns the response and its body.
func (h *harness) send(method, path, token string, body any, headers map[string]string) (*http.Response, map[string]any) {
	h.t.Helper()
	var r io.Reader
	if body != nil {
		data, _ := json.Marshal(body)
		r = bytes.NewReader(data)
	}
	req, _ := http.NewRequest(method, h.api.URL+path, r)
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	var out map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&out)
	return resp, out
}

func TestRequestsCarryIDsIntoErrorsAndLogs(t *testing.T) {
	h, logs := observedHarness(t)

	// A request ID is made, returned, and quoted in the error.
	resp, body := h.send("GET", "/v1/account", "", nil, nil)
	id := resp.Header.Get("X-Request-ID")
	e, _ := body["error"].(map[string]any)
	if len(id) != 16 || e["request_id"] != id {
		t.Fatalf("request id %q, error %v", id, body)
	}

	// The app's own ID and trace are kept; a malformed ID is replaced.
	const trace = "4bf92f3577b34da6a3ce929d0e0e4736"
	resp, _ = h.send("GET", "/v1/account", "", nil, map[string]string{
		"X-Request-ID": "app-req-0001",
		"traceparent":  "00-" + trace + "-00f067aa0ba902b7-01",
	})
	if got := resp.Header.Get("X-Request-ID"); got != "app-req-0001" {
		t.Fatalf("kept id: %q", got)
	}
	resp, _ = h.send("GET", "/v1/account", "", nil, map[string]string{"X-Request-ID": "bad id!"})
	if got := resp.Header.Get("X-Request-ID"); got == "bad id!" || len(got) != 16 {
		t.Fatalf("replaced id: %q", got)
	}

	lines := logs.lines(t, "request")
	if len(lines) != 3 {
		t.Fatalf("%d request lines", len(lines))
	}
	l := lines[1]
	if l["request_id"] != "app-req-0001" || l["trace_id"] != trace || l["route"] != "GET /v1/account" ||
		l["status"] != float64(401) || l["error"] != "unauthorized" {
		t.Fatalf("log line: %v", l)
	}
}

func TestAIRequestsAreLoggedWithModelAndTokensNotContent(t *testing.T) {
	h, logs := observedHarness(t)
	token := h.signup("ada@example.com")["access_token"].(string)
	body := chatBody("summary")
	body["messages"] = []llm.Message{
		{Role: "system", Content: "Be brief."},
		{Role: "user", Content: "secret meeting words"},
	}
	resp, _ := h.send("POST", "/v1/ai/chat", token, body, map[string]string{
		"X-VoxBar-Client": "voxbar/1.4.57 (macos 15.1; arm64; en)",
	})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("chat: %d", resp.StatusCode)
	}
	var chat map[string]any
	for _, l := range logs.lines(t, "request") {
		if l["route"] == "POST /v1/ai/chat" {
			chat = l
		}
	}
	if chat == nil {
		t.Fatal("no chat line")
	}
	for k, want := range map[string]any{
		"feature": "summary", "provider": "up", "model": "small",
		"input_tokens": float64(120), "output_tokens": float64(30),
		"client": "voxbar/1.4.57 (macos 15.1; arm64; en)",
	} {
		if chat[k] != want {
			t.Fatalf("%s = %v, want %v (%v)", k, chat[k], want, chat)
		}
	}
	if chat["account"] == "" || chat["upstream_ms"] == nil {
		t.Fatalf("account / upstream time missing: %v", chat)
	}
	raw := logs.raw()
	if strings.Contains(raw, "secret meeting words") || strings.Contains(raw, "ada@example.com") {
		t.Fatal("content or email in the log")
	}
}

func TestMetricsNeedTheirToken(t *testing.T) {
	h := newHarness(t)
	if status, _ := h.do("GET", "/metrics", "", nil); status != http.StatusNotFound {
		t.Fatalf("no token configured: %d", status)
	}
	h.srv.Config.MetricsToken = "metrics-secret"
	if status, _ := h.do("GET", "/metrics", "wrong", nil); status != http.StatusUnauthorized {
		t.Fatalf("wrong token: %d", status)
	}
	token := h.signup("bo@example.com")["access_token"].(string)
	h.do("POST", "/v1/ai/chat", token, chatBody("summary"))
	h.do("POST", "/v1/ai/chat", token, chatBody("translate")) // free plan: upgrade_required

	req, _ := http.NewRequest("GET", h.api.URL+"/metrics", nil)
	req.Header.Set("Authorization", "Bearer metrics-secret")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(resp.Body)
	text := string(data)
	for _, want := range []string{
		`voxbar_http_requests_total{route="POST /v1/ai/chat",status="200",code=""} 1`,
		`voxbar_http_requests_total{route="POST /v1/ai/chat",status="403",code="upgrade_required"} 1`,
		`voxbar_ai_requests_total{feature="summary",model="small",outcome="ok"} 1`,
		`voxbar_ai_tokens_total{feature="summary",model="small",direction="input"} 120`,
		`voxbar_ai_upstream_seconds_count{model="small"} 1`,
		`voxbar_build_info{version="dev",`,
		`# TYPE voxbar_http_request_duration_seconds histogram`,
	} {
		if !strings.Contains(text, want) {
			t.Fatalf("metrics lack %q:\n%s", want, text)
		}
	}
}

// failingProvider is a model API that is overloaded.
type failingProvider struct{}

func (failingProvider) Complete(context.Context, llm.Request) (string, llm.Usage, error) {
	return "", llm.Usage{}, errors.New("upstream: 529\n  overloaded")
}

func (failingProvider) Stream(context.Context, llm.Request, func(string) error) (llm.Usage, error) {
	return llm.Usage{}, errors.New("upstream: 529 overloaded")
}

// failingStore doesn't answer pings.
type failingStore struct{ *store.Memory }

func (failingStore) Ping(context.Context) error { return errors.New("connection refused") }

func TestReadinessChecksTheStore(t *testing.T) {
	h := newHarness(t)
	if status, body := h.do("GET", "/readyz", "", nil); status != http.StatusOK || body["status"] != "ready" {
		t.Fatalf("ready: %d %v", status, body)
	}
	h.srv.Store = failingStore{h.store}
	if status, body := h.do("GET", "/readyz", "", nil); status != http.StatusServiceUnavailable || errorCode(body) != "not_ready" {
		t.Fatalf("not ready: %d %v", status, body)
	}
	if status, body := h.do("GET", "/healthz", "", nil); status != http.StatusOK || body["version"] != "dev" {
		t.Fatalf("health: %d %v", status, body)
	}
}

func TestPanicsBecomeA500WithTheRequestID(t *testing.T) {
	h, logs := observedHarness(t)
	handler := h.srv.observe(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		panic("boom")
	}))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, httptest.NewRequest("GET", "/x", nil))
	var body map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &body)
	e, _ := body["error"].(map[string]any)
	if rec.Code != http.StatusInternalServerError || e["request_id"] != rec.Header().Get("X-Request-ID") {
		t.Fatalf("%d %v", rec.Code, body)
	}
	if p := logs.lines(t, "panic"); len(p) != 1 || !strings.Contains(p[0]["stack"].(string), "observe_test.go") {
		t.Fatalf("panic log: %v", p)
	}
	if h.srv.metrics.panics.Value() != 1 {
		t.Fatal("panic not counted")
	}
}

func TestUpstreamFailuresSayWhyInTheLog(t *testing.T) {
	h, logs := observedHarness(t)
	token := h.signup("cy@example.com")["access_token"].(string)
	h.srv.Providers["up"] = failingProvider{}
	status, body := h.do("POST", "/v1/ai/chat", token, chatBody("summary"))
	if status != http.StatusBadGateway || errorCode(body) != "upstream_error" {
		t.Fatalf("%d %v", status, body)
	}
	var line map[string]any
	for _, l := range logs.lines(t, "request") {
		if l["route"] == "POST /v1/ai/chat" {
			line = l
		}
	}
	if line["level"] != "WARN" || line["upstream_error"] != "upstream: 529 overloaded" || line["model"] != "small" {
		t.Fatalf("line: %v", line)
	}
}
