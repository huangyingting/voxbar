package api

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/huangyingting/voxbar/server/internal/config"
	"github.com/huangyingting/voxbar/server/internal/llm"
	"github.com/huangyingting/voxbar/server/internal/store"
)

const modelsYAML = `
providers:
  up:
    type: openai
    base_url: %s
plans:
  free:
    monthly_tokens: 1000
    features: [summary, ask, output, subject]
  pro:
    monthly_tokens: 100000
    features: ["*"]
routes:
  default:
    free: up/small
    pro: up/large
  translate:
    pro: up/fast
`

// upstream is a fake OpenAI-compatible API that records the models asked
// for and answers "hello world".
type upstream struct {
	models []string
	// reply replaces "hello world" (for capabilities that want JSON).
	reply string
	// bodies are the request bodies received.
	bodies []map[string]any
}

func (u *upstream) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	var raw map[string]any
	_ = json.NewDecoder(r.Body).Decode(&raw)
	u.bodies = append(u.bodies, raw)
	model, _ := raw["model"].(string)
	stream, _ := raw["stream"].(bool)
	u.models = append(u.models, model)
	if !stream {
		content := "hello world"
		if u.reply != "" {
			content = u.reply
		}
		data, _ := json.Marshal(content)
		fmt.Fprintf(w, `{"choices":[{"message":{"role":"assistant","content":%s}}],
			"usage":{"prompt_tokens":120,"completion_tokens":30}}`, data)
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	for _, part := range []string{"hello", " world"} {
		fmt.Fprintf(w, "data: {\"choices\":[{\"delta\":{\"content\":%q}}]}\n\n", part)
	}
	fmt.Fprint(w, "data: {\"choices\":[],\"usage\":{\"prompt_tokens\":120,\"completion_tokens\":30}}\n\n")
	fmt.Fprint(w, "data: [DONE]\n\n")
}

type harness struct {
	t        *testing.T
	srv      *Server
	api      *httptest.Server
	upstream *upstream
	store    *store.Memory
	now      time.Time
}

func newHarness(t *testing.T) *harness {
	t.Helper()
	up := &upstream{}
	upSrv := httptest.NewServer(up)
	t.Cleanup(upSrv.Close)
	models, err := config.ParseModels([]byte(fmt.Sprintf(modelsYAML, upSrv.URL)))
	if err != nil {
		t.Fatal(err)
	}
	cfg := config.Config{
		JWTSecret:             []byte(strings.Repeat("s", 32)),
		AccessTokenTTL:        time.Hour,
		RefreshTokenTTL:       24 * time.Hour,
		AIRequestsPerMinute:   100,
		AuthRequestsPerMinute: 100,
		PublicURL:             "https://voxbar.test",
		Models:                models,
	}
	st := store.NewMemory()
	srv, err := New(cfg, st, nil)
	if err != nil {
		t.Fatal(err)
	}
	h := &harness{t: t, srv: srv, upstream: up, store: st, now: time.Date(2026, 12, 13, 10, 0, 0, 0, time.UTC)}
	srv.Now = func() time.Time { return h.now }
	srv.Tokens.Now = srv.Now
	st.Now = srv.Now
	h.api = httptest.NewServer(srv.Handler())
	t.Cleanup(h.api.Close)
	return h
}

func (h *harness) do(method, path, token string, body any) (int, map[string]any) {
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
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	var out map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&out)
	return resp.StatusCode, out
}

func (h *harness) signup(email string) map[string]any {
	h.t.Helper()
	status, body := h.do("POST", "/v1/auth/signup", "", map[string]string{"email": email, "password": "correct horse"})
	if status != http.StatusCreated {
		h.t.Fatalf("signup: %d %v", status, body)
	}
	return body
}

func errorCode(body map[string]any) string {
	e, _ := body["error"].(map[string]any)
	code, _ := e["code"].(string)
	return code
}

func chatBody(feature string) map[string]any {
	return map[string]any{
		"feature":  feature,
		"messages": []llm.Message{{Role: "system", Content: "Be brief."}, {Role: "user", Content: "Hi"}},
	}
}

func TestSignupLoginRefreshLogout(t *testing.T) {
	h := newHarness(t)
	sess := h.signup("Ada@Example.com ")

	status, body := h.do("POST", "/v1/auth/signup", "", map[string]string{"email": "ada@example.com", "password": "another one"})
	if status != http.StatusConflict || errorCode(body) != "email_taken" {
		t.Fatalf("duplicate signup: %d %v", status, body)
	}
	status, body = h.do("POST", "/v1/auth/login", "", map[string]string{"email": "ada@example.com", "password": "wrong password"})
	if status != http.StatusUnauthorized {
		t.Fatalf("wrong password: %d %v", status, body)
	}
	status, _ = h.do("POST", "/v1/auth/login", "", map[string]string{"email": "ADA@example.com", "password": "correct horse"})
	if status != http.StatusOK {
		t.Fatalf("login: %d", status)
	}

	// Refresh tokens rotate: the old one stops working.
	status, next := h.do("POST", "/v1/auth/refresh", "", map[string]string{"refresh_token": sess["refresh_token"].(string)})
	if status != http.StatusOK || next["access_token"] == "" {
		t.Fatalf("refresh: %d %v", status, next)
	}
	status, _ = h.do("POST", "/v1/auth/refresh", "", map[string]string{"refresh_token": sess["refresh_token"].(string)})
	if status != http.StatusUnauthorized {
		t.Fatalf("reused refresh token: %d", status)
	}
	h.do("POST", "/v1/auth/logout", "", map[string]string{"refresh_token": next["refresh_token"].(string)})
	status, _ = h.do("POST", "/v1/auth/refresh", "", map[string]string{"refresh_token": next["refresh_token"].(string)})
	if status != http.StatusUnauthorized {
		t.Fatalf("refresh after logout: %d", status)
	}
}

func TestSignupRejectsBadInput(t *testing.T) {
	h := newHarness(t)
	for _, c := range []struct{ email, password, code string }{
		{"not-an-email", "long enough", "invalid_email"},
		{"bob@example.com", "short", "weak_password"},
	} {
		status, body := h.do("POST", "/v1/auth/signup", "", map[string]string{"email": c.email, "password": c.password})
		if status != http.StatusBadRequest || errorCode(body) != c.code {
			t.Errorf("%s/%s: %d %v", c.email, c.password, status, body)
		}
	}
}

func TestAccessTokenRequiredAndExpires(t *testing.T) {
	h := newHarness(t)
	token := h.signup("ada@example.com")["access_token"].(string)
	if status, _ := h.do("GET", "/v1/account", "", nil); status != http.StatusUnauthorized {
		t.Fatalf("no token: %d", status)
	}
	if status, _ := h.do("GET", "/v1/account", token+"x", nil); status != http.StatusUnauthorized {
		t.Fatalf("tampered token: %d", status)
	}
	h.now = h.now.Add(2 * time.Hour)
	if status, _ := h.do("GET", "/v1/account", token, nil); status != http.StatusUnauthorized {
		t.Fatalf("expired token: %d", status)
	}
}

func TestChatRoutesByPlanAndCountsUsage(t *testing.T) {
	h := newHarness(t)
	token := h.signup("ada@example.com")["access_token"].(string)

	status, body := h.do("POST", "/v1/ai/chat", token, chatBody("summary"))
	if status != http.StatusOK || body["text"] != "hello world" {
		t.Fatalf("chat: %d %v", status, body)
	}
	status, account := h.do("GET", "/v1/account", token, nil)
	usage := account["usage"].(map[string]any)
	if status != http.StatusOK || account["plan"] != "free" || usage["tokens_used"].(float64) != 150 {
		t.Fatalf("account: %d %v", status, account)
	}

	// Pro features need Pro.
	status, body = h.do("POST", "/v1/ai/chat", token, chatBody("translate"))
	if status != http.StatusForbidden || errorCode(body) != "upgrade_required" {
		t.Fatalf("free translate: %d %v", status, body)
	}
	accountID := account["id"].(string)
	if err := h.store.SetPlan(t.Context(), accountID, "pro", nil); err != nil {
		t.Fatal(err)
	}
	h.do("POST", "/v1/ai/chat", token, chatBody("translate"))
	h.do("POST", "/v1/ai/chat", token, chatBody("ask"))
	want := []string{"small", "fast", "large"}
	if fmt.Sprint(h.upstream.models) != fmt.Sprint(want) {
		t.Fatalf("models %v, want %v", h.upstream.models, want)
	}
}

func TestChatStopsAtTheMonthlyAllowance(t *testing.T) {
	h := newHarness(t)
	token := h.signup("ada@example.com")["access_token"].(string)
	for i := 0; i < 7; i++ { // 7 × 150 tokens > 1000
		h.do("POST", "/v1/ai/chat", token, chatBody("summary"))
	}
	status, body := h.do("POST", "/v1/ai/chat", token, chatBody("summary"))
	if status != http.StatusTooManyRequests || errorCode(body) != "quota_exceeded" {
		t.Fatalf("over quota: %d %v", status, body)
	}
	// A new month starts over.
	h.now = h.now.AddDate(0, 1, 0)
	_, sess := h.do("POST", "/v1/auth/login", "", map[string]string{"email": "ada@example.com", "password": "correct horse"})
	status, _ = h.do("POST", "/v1/ai/chat", sess["access_token"].(string), chatBody("summary"))
	if status != http.StatusOK {
		t.Fatalf("next month: %d", status)
	}
}

func TestChatRejectsUnknownFeaturesAndRoles(t *testing.T) {
	h := newHarness(t)
	token := h.signup("ada@example.com")["access_token"].(string)
	status, body := h.do("POST", "/v1/ai/chat", token, chatBody("mine_bitcoin"))
	if status != http.StatusBadRequest || errorCode(body) != "unknown_feature" {
		t.Fatalf("unknown feature: %d %v", status, body)
	}
	status, _ = h.do("POST", "/v1/ai/chat", token, map[string]any{
		"feature": "summary", "messages": []llm.Message{{Role: "tool", Content: "x"}},
	})
	if status != http.StatusBadRequest {
		t.Fatalf("bad role: %d", status)
	}
}

func TestChatStreams(t *testing.T) {
	h := newHarness(t)
	token := h.signup("ada@example.com")["access_token"].(string)
	body := chatBody("summary")
	body["stream"] = true
	data, _ := json.Marshal(body)
	req, _ := http.NewRequest("POST", h.api.URL+"/v1/ai/chat", bytes.NewReader(data))
	req.Header.Set("Authorization", "Bearer "+token)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	text := string(raw)
	for _, want := range []string{`{"delta":"hello"}`, `{"delta":" world"}`, `"done":true`, `"output_tokens":30`} {
		if !strings.Contains(text, want) {
			t.Fatalf("stream lacks %s:\n%s", want, text)
		}
	}
}

func TestDeleteAccountRemovesEverything(t *testing.T) {
	h := newHarness(t)
	sess := h.signup("ada@example.com")
	token := sess["access_token"].(string)
	h.do("POST", "/v1/ai/chat", token, chatBody("summary"))
	if status, _ := h.do("DELETE", "/v1/account", token, nil); status != http.StatusNoContent {
		t.Fatalf("delete: %d", status)
	}
	if status, _ := h.do("GET", "/v1/account", token, nil); status != http.StatusUnauthorized {
		t.Fatalf("deleted account still works: %d", status)
	}
	status, _ := h.do("POST", "/v1/auth/refresh", "", map[string]string{"refresh_token": sess["refresh_token"].(string)})
	if status != http.StatusUnauthorized {
		t.Fatalf("refresh after delete: %d", status)
	}
}

func TestSignInIsRateLimited(t *testing.T) {
	h := newHarness(t)
	h.srv.Config.AuthRequestsPerMinute = 3
	h.api.Close()
	h.api = httptest.NewServer(h.srv.Handler())
	for i := 0; i < 3; i++ {
		h.do("POST", "/v1/auth/login", "", map[string]string{"email": "x@example.com", "password": "whatever1"})
	}
	status, body := h.do("POST", "/v1/auth/login", "", map[string]string{"email": "x@example.com", "password": "whatever1"})
	if status != http.StatusTooManyRequests || errorCode(body) != "rate_limited" {
		t.Fatalf("4th attempt: %d %v", status, body)
	}
}

// ---- billing ----

func TestStripeWebhookUpgradesAndDowngrades(t *testing.T) {
	h := newHarness(t)
	token := h.signup("ada@example.com")["access_token"].(string)
	_, account := h.do("GET", "/v1/account", token, nil)
	id := account["id"].(string)

	stripeAPI := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/v1/customers":
			fmt.Fprint(w, `{"id":"cus_1"}`)
		case "/v1/checkout/sessions":
			if r.FormValue("client_reference_id") != id || r.FormValue("customer") != "cus_1" {
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			fmt.Fprint(w, `{"url":"https://checkout.stripe.test/c/1"}`)
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer stripeAPI.Close()
	h.srv.Config.Stripe = config.Stripe{SecretKey: "sk_test", WebhookSecret: "whsec", PriceID: "price_pro", BaseURL: stripeAPI.URL}
	h.srv.Stripe = newStripe(h.srv.Config.Stripe)

	status, body := h.do("POST", "/v1/billing/checkout", token, nil)
	if status != http.StatusOK || body["url"] != "https://checkout.stripe.test/c/1" {
		t.Fatalf("checkout: %d %v", status, body)
	}

	send := func(payload string, secret string) int {
		ts := h.now.Unix()
		mac := hmac.New(sha256.New, []byte(secret))
		fmt.Fprintf(mac, "%d.%s", ts, payload)
		req, _ := http.NewRequest("POST", h.api.URL+"/v1/billing/webhook", strings.NewReader(payload))
		req.Header.Set("Stripe-Signature", fmt.Sprintf("t=%d,v1=%s", ts, hex.EncodeToString(mac.Sum(nil))))
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp.StatusCode
	}
	plan := func() string {
		_, a := h.do("GET", "/v1/account", token, nil)
		return a["plan"].(string)
	}

	forged := fmt.Sprintf(`{"type":"checkout.session.completed","data":{"object":{"customer":"cus_1","client_reference_id":%q}}}`, id)
	if status := send(forged, "not the secret"); status != http.StatusBadRequest {
		t.Fatalf("forged webhook: %d", status)
	}
	if plan() != "free" {
		t.Fatal("forged webhook upgraded the account")
	}
	if status := send(forged, "whsec"); status != http.StatusOK || plan() != "pro" {
		t.Fatalf("checkout completed: %d %s", status, plan())
	}
	end := h.now.Add(30 * 24 * time.Hour).Unix()
	send(fmt.Sprintf(`{"type":"customer.subscription.updated","data":{"object":{"customer":"cus_1","status":"active","current_period_end":%d}}}`, end), "whsec")
	if plan() != "pro" {
		t.Fatal("active subscription lost Pro")
	}
	// A paid period that lapsed without renewal falls back to free.
	h.now = h.now.Add(40 * 24 * time.Hour)
	_, sess := h.do("POST", "/v1/auth/login", "", map[string]string{"email": "ada@example.com", "password": "correct horse"})
	token = sess["access_token"].(string)
	if plan() != "free" {
		t.Fatal("lapsed subscription kept Pro")
	}
	send(`{"type":"customer.subscription.deleted","data":{"object":{"customer":"cus_1","status":"canceled"}}}`, "whsec")
	if plan() != "free" {
		t.Fatal("canceled subscription kept Pro")
	}
}
