// Package api is the VoxBar Cloud HTTP API: sign-in, account and usage,
// the AI features, and billing.
package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/mail"
	"strings"
	"sync"
	"time"

	"github.com/huangyingting/voxbar/server/internal/auth"
	"github.com/huangyingting/voxbar/server/internal/billing"
	"github.com/huangyingting/voxbar/server/internal/capabilities"
	"github.com/huangyingting/voxbar/server/internal/config"
	"github.com/huangyingting/voxbar/server/internal/llm"
	"github.com/huangyingting/voxbar/server/internal/store"
)

// Features are the AI features the app calls. Which ones a plan includes
// is set in the models config.
var Features = []string{
	"summary",   // meeting notes and summary sections
	"ask",       // questions about meetings and documents
	"dictation", // dictation polish
	"notes",     // rewrite a note
	"knowledge", // memory suggestions from meetings
	"catch_up",  // "Catch me up" during a recording
	"translate", // transcript translation
	"polish",    // transcript proofreading
	"brief",     // daily, weekly and pre-meeting briefs
	"skill",     // custom AI skills
	"output",    // built-in outputs: follow-up email, minutes, CRM update…
	"subject",   // where a customer, course or project stands
}

func knownFeature(f string) bool {
	for _, known := range Features {
		if known == f {
			return true
		}
	}
	return false
}

const (
	maxBodyBytes  = 4 << 20 // transcripts can be long
	maxPromptRune = 600_000
	maxOutTokens  = 8192
)

// Server serves the API.
type Server struct {
	Config    config.Config
	Store     store.Store
	Providers map[string]llm.Provider
	Stripe    *billing.Stripe // nil when billing is off
	Tokens    auth.Tokens
	Log       *slog.Logger
	Now       func() time.Time
	// TrustProxy takes the client IP from X-Forwarded-For.
	TrustProxy bool
	// Version is the build's version (reported by /healthz and /metrics).
	Version string

	aiLimit        *limiter
	authLimit      *limiter
	feedbackLimit  *limiter
	telemetryLimit *limiter
	metrics        *serverMetrics
	status         *statusFile
}

// New builds a server from cfg.
func New(cfg config.Config, st store.Store, log *slog.Logger) (*Server, error) {
	providers := map[string]llm.Provider{}
	var entra *llm.EntraToken
	for name, p := range cfg.Models.Providers {
		opts := llm.Options{BaseURL: p.BaseURL, APIKey: p.APIKey, ReasoningEffort: p.ReasoningEffort}
		if p.Auth == "entra" && p.APIKey == "" {
			if entra == nil {
				var err error
				if entra, err = llm.NewEntraToken(""); err != nil {
					return nil, fmt.Errorf("provider %s: entra id: %w", name, err)
				}
			}
			opts.Credential = entra
		}
		provider, err := llm.NewWithOptions(p.Type, opts)
		if err != nil {
			return nil, fmt.Errorf("provider %s: %w", name, err)
		}
		providers[name] = provider
	}
	s := &Server{
		Config:    cfg,
		Store:     st,
		Providers: providers,
		Tokens:    auth.Tokens{Secret: cfg.JWTSecret, TTL: cfg.AccessTokenTTL},
		Log:       log,
	}
	if cfg.Stripe.Enabled() {
		s.Stripe = newStripe(cfg.Stripe)
	}
	return s, nil
}

func newStripe(c config.Stripe) *billing.Stripe {
	return &billing.Stripe{SecretKey: c.SecretKey, WebhookSecret: c.WebhookSecret, BaseURL: c.BaseURL}
}

func (s *Server) now() time.Time {
	if s.Now != nil {
		return s.Now()
	}
	return time.Now()
}

// Handler returns the API routes.
func (s *Server) Handler() http.Handler {
	s.aiLimit = newLimiter(s.Config.AIRequestsPerMinute, time.Minute)
	s.authLimit = newLimiter(s.Config.AuthRequestsPerMinute, time.Minute)
	s.feedbackLimit = newFeedbackLimiter()
	s.telemetryLimit = newTelemetryLimiter()
	if s.Version == "" {
		s.Version = "dev"
	}
	s.metrics = newServerMetrics(s.Version)
	s.status = &statusFile{path: s.Config.StatusFile}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "version": s.Version})
	})
	mux.HandleFunc("GET /readyz", s.ready)
	mux.HandleFunc("GET /metrics", s.metricsHandler)
	mux.HandleFunc("GET /v1/status", s.statusHandler)
	// Too old an app is asked to update before it signs in or uses AI;
	// signing out and deleting the account always work.
	current := s.requireCurrentApp
	mux.HandleFunc("POST /v1/auth/signup", current(s.limitIP(s.signup)))
	mux.HandleFunc("POST /v1/auth/login", current(s.limitIP(s.login)))
	mux.HandleFunc("POST /v1/auth/refresh", current(s.limitIP(s.refresh)))
	mux.HandleFunc("POST /v1/auth/logout", s.logout)
	mux.HandleFunc("GET /v1/account", s.authed(s.account))
	mux.HandleFunc("DELETE /v1/account", s.authed(s.deleteAccount))
	mux.HandleFunc("POST /v1/ai/chat", current(s.authed(s.chat)))
	mux.HandleFunc("POST /v1/ai/run", current(s.authed(s.run)))
	mux.HandleFunc("POST /v1/billing/checkout", s.authed(s.checkout))
	mux.HandleFunc("POST /v1/billing/portal", s.authed(s.portal))
	mux.HandleFunc("POST /v1/billing/webhook", s.webhook)
	mux.HandleFunc("POST /v1/feedback", s.limitFeedback(s.feedback))
	mux.HandleFunc("POST /v1/telemetry", s.limitTelemetry(s.telemetry))
	return s.observe(mux)
}

// ---- helpers ----

type apiError struct {
	Code    string `json:"code"`
	Message string `json:"message"`
	// RequestID is what to quote to support (also the X-Request-ID header).
	RequestID string `json:"request_id,omitempty"`
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	e := apiError{Code: code, Message: message}
	if sw, ok := w.(*statusWriter); ok && sw.trace != nil {
		sw.trace.ErrorCode = code
		e.RequestID = sw.trace.RequestID
	}
	writeJSON(w, status, map[string]apiError{"error": e})
}

func readJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	r.Body = http.MaxBytesReader(w, r.Body, maxBodyBytes)
	if err := json.NewDecoder(r.Body).Decode(v); err != nil {
		writeError(w, http.StatusBadRequest, "bad_request", "The request body is not valid JSON.")
		return false
	}
	return true
}

type statusWriter struct {
	http.ResponseWriter
	status int
	wrote  bool
	trace  *trace
}

func (w *statusWriter) WriteHeader(status int) {
	w.status = status
	w.wrote = true
	w.ResponseWriter.WriteHeader(status)
}

func (w *statusWriter) Write(b []byte) (int, error) {
	w.wrote = true
	return w.ResponseWriter.Write(b)
}

func (w *statusWriter) Flush() {
	if f, ok := w.ResponseWriter.(http.Flusher); ok {
		f.Flush()
	}
}

func (s *Server) clientIP(r *http.Request) string {
	if s.TrustProxy {
		if fwd := r.Header.Get("X-Forwarded-For"); fwd != "" {
			first, _, _ := strings.Cut(fwd, ",")
			return strings.TrimSpace(first)
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func (s *Server) limitIP(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !s.authLimit.allow(s.clientIP(r), s.now()) {
			writeError(w, http.StatusTooManyRequests, "rate_limited", "Too many attempts. Try again in a minute.")
			return
		}
		next(w, r)
	}
}

// authed requires a valid access token and loads the account.
func (s *Server) authed(next func(http.ResponseWriter, *http.Request, store.Account)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok {
			writeError(w, http.StatusUnauthorized, "unauthorized", "Sign in to VoxBar Cloud.")
			return
		}
		id, err := s.Tokens.Verify(strings.TrimSpace(token))
		if err != nil {
			writeError(w, http.StatusUnauthorized, "unauthorized", "Your session expired. Sign in again.")
			return
		}
		account, err := s.Store.AccountByID(r.Context(), id)
		if err != nil {
			writeError(w, http.StatusUnauthorized, "unauthorized", "This account no longer exists.")
			return
		}
		traceOf(r).Account = account.ID
		next(w, r, account)
	}
}

// ---- sign-in ----

type credentials struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

type session struct {
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	ExpiresIn    int64  `json:"expires_in"`
}

func normalizeEmail(raw string) (string, bool) {
	email := strings.ToLower(strings.TrimSpace(raw))
	addr, err := mail.ParseAddress(email)
	if err != nil || addr.Address != email || !strings.Contains(email, "@") {
		return "", false
	}
	return email, true
}

func (s *Server) startSession(ctx context.Context, accountID string) (session, error) {
	token, hash := auth.NewRefreshToken()
	err := s.Store.SaveRefreshToken(ctx, hash, accountID, s.now().Add(s.Config.RefreshTokenTTL))
	return session{
		AccessToken:  s.Tokens.Issue(accountID),
		RefreshToken: token,
		ExpiresIn:    int64(s.Config.AccessTokenTTL.Seconds()),
	}, err
}

func (s *Server) signup(w http.ResponseWriter, r *http.Request) {
	var c credentials
	if !readJSON(w, r, &c) {
		return
	}
	email, ok := normalizeEmail(c.Email)
	if !ok {
		writeError(w, http.StatusBadRequest, "invalid_email", "Enter a valid email address.")
		return
	}
	if len(c.Password) < 8 || len(c.Password) > 72 {
		writeError(w, http.StatusBadRequest, "weak_password", "Use a password of 8 to 72 characters.")
		return
	}
	hash, err := auth.HashPassword(c.Password)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "Something went wrong.")
		return
	}
	account, err := s.Store.CreateAccount(r.Context(), email, hash)
	if errors.Is(err, store.ErrEmailTaken) {
		writeError(w, http.StatusConflict, "email_taken", "An account with this email already exists. Sign in instead.")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "Something went wrong.")
		return
	}
	sess, err := s.startSession(r.Context(), account.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "Something went wrong.")
		return
	}
	writeJSON(w, http.StatusCreated, sess)
}

func (s *Server) login(w http.ResponseWriter, r *http.Request) {
	var c credentials
	if !readJSON(w, r, &c) {
		return
	}
	email, _ := normalizeEmail(c.Email)
	account, err := s.Store.AccountByEmail(r.Context(), email)
	if err != nil {
		auth.WasteTime(c.Password)
	}
	if err != nil || !auth.CheckPassword(account.PasswordHash, c.Password) {
		writeError(w, http.StatusUnauthorized, "invalid_credentials", "Wrong email or password.")
		return
	}
	sess, err := s.startSession(r.Context(), account.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "Something went wrong.")
		return
	}
	writeJSON(w, http.StatusOK, sess)
}

type refreshRequest struct {
	RefreshToken string `json:"refresh_token"`
}

func (s *Server) refresh(w http.ResponseWriter, r *http.Request) {
	var req refreshRequest
	if !readJSON(w, r, &req) {
		return
	}
	// Refresh tokens rotate: each one works once.
	accountID, err := s.Store.ConsumeRefreshToken(r.Context(), auth.HashRefreshToken(req.RefreshToken))
	if err != nil {
		writeError(w, http.StatusUnauthorized, "unauthorized", "Your session expired. Sign in again.")
		return
	}
	sess, err := s.startSession(r.Context(), accountID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "Something went wrong.")
		return
	}
	writeJSON(w, http.StatusOK, sess)
}

func (s *Server) logout(w http.ResponseWriter, r *http.Request) {
	var req refreshRequest
	if !readJSON(w, r, &req) {
		return
	}
	_, _ = s.Store.ConsumeRefreshToken(r.Context(), auth.HashRefreshToken(req.RefreshToken))
	w.WriteHeader(http.StatusNoContent)
}

// ---- account ----

type featureStatus struct {
	Name     string `json:"name"`
	Included bool   `json:"included"`
}

type accountResponse struct {
	ID            string          `json:"id"`
	Email         string          `json:"email"`
	Plan          string          `json:"plan"`
	PlanExpiresAt *time.Time      `json:"plan_expires_at"`
	Usage         usageResponse   `json:"usage"`
	Features      []featureStatus `json:"features"`
	Billing       bool            `json:"billing"`
}

type usageResponse struct {
	Period      string `json:"period"`
	TokensUsed  int64  `json:"tokens_used"`
	TokensLimit int64  `json:"tokens_limit"`
}

func (s *Server) plan(account store.Account) (string, config.Plan) {
	name := account.EffectivePlan(s.now())
	p, ok := s.Config.Models.Plans[name]
	if !ok {
		name = "free"
		p = s.Config.Models.Plans["free"]
	}
	return name, p
}

func (s *Server) account(w http.ResponseWriter, r *http.Request, account store.Account) {
	name, p := s.plan(account)
	period := store.Period(s.now())
	usage, err := s.Store.Usage(r.Context(), account.ID, period)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "Something went wrong.")
		return
	}
	resp := accountResponse{
		ID:            account.ID,
		Email:         account.Email,
		Plan:          name,
		PlanExpiresAt: account.PlanExpiresAt,
		Usage:         usageResponse{Period: period, TokensUsed: usage.Tokens(), TokensLimit: p.MonthlyTokens},
		Billing:       s.Stripe != nil,
	}
	for _, f := range Features {
		resp.Features = append(resp.Features, featureStatus{Name: f, Included: p.Includes(f)})
	}
	writeJSON(w, http.StatusOK, resp)
}

func (s *Server) deleteAccount(w http.ResponseWriter, r *http.Request, account store.Account) {
	if err := s.Store.DeleteAccount(r.Context(), account.ID); err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "Something went wrong.")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// ---- AI ----

type chatRequest struct {
	Feature     string        `json:"feature"`
	Messages    []llm.Message `json:"messages"`
	MaxTokens   int           `json:"max_tokens"`
	Temperature *float64      `json:"temperature"`
	Stream      bool          `json:"stream"`
}

type usageJSON struct {
	InputTokens  int64 `json:"input_tokens"`
	OutputTokens int64 `json:"output_tokens"`
}

func (s *Server) chat(w http.ResponseWriter, r *http.Request, account store.Account) {
	var req chatRequest
	if !readJSON(w, r, &req) {
		return
	}
	if !knownFeature(req.Feature) {
		writeError(w, http.StatusBadRequest, "unknown_feature", "Unknown feature.")
		return
	}
	runes := 0
	for _, m := range req.Messages {
		if m.Role != "system" && m.Role != "user" && m.Role != "assistant" {
			writeError(w, http.StatusBadRequest, "bad_request", "Messages need a system, user or assistant role.")
			return
		}
		runes += len([]rune(m.Content))
	}
	if len(req.Messages) == 0 || runes > maxPromptRune {
		writeError(w, http.StatusRequestEntityTooLarge, "too_large", "This request is too long.")
		return
	}
	provider, model, ok := s.admit(w, r, account, req.Feature)
	if !ok {
		return
	}
	period := store.Period(s.now())
	maxTokens := req.MaxTokens
	if maxTokens <= 0 || maxTokens > maxOutTokens {
		maxTokens = maxOutTokens
	}
	call := llm.Request{Model: model, Messages: req.Messages, MaxTokens: maxTokens, Temperature: req.Temperature}

	t := traceOf(r)
	record := func(usage llm.Usage, output string) usageJSON {
		// Estimate when the upstream doesn't report usage (~4 chars a token).
		if usage.InputTokens == 0 {
			usage.InputTokens = int64(runes/4 + 1)
		}
		if usage.OutputTokens == 0 {
			usage.OutputTokens = int64(len([]rune(output))/4 + 1)
		}
		// The request is done: count it even if the client went away.
		ctx := context.WithoutCancel(r.Context())
		if err := s.Store.AddUsage(ctx, account.ID, period, req.Feature, usage.InputTokens, usage.OutputTokens); err != nil && s.Log != nil {
			s.Log.Error("usage not recorded", "request_id", t.RequestID, "err", err)
		}
		t.InputTokens, t.OutputTokens = usage.InputTokens, usage.OutputTokens
		return usageJSON{InputTokens: usage.InputTokens, OutputTokens: usage.OutputTokens}
	}

	started := time.Now()
	if !req.Stream {
		text, usage, err := provider.Complete(r.Context(), call)
		t.UpstreamMs = msSince(started)
		if err != nil {
			s.upstreamFailed(w, r, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"text": text, "usage": record(usage, text)})
		return
	}

	flusher, _ := w.(http.Flusher)
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.WriteHeader(http.StatusOK)
	send := func(v any) error {
		data, _ := json.Marshal(v)
		if _, err := io.WriteString(w, "data: "+string(data)+"\n\n"); err != nil {
			return err
		}
		if flusher != nil {
			flusher.Flush()
		}
		return nil
	}
	var out strings.Builder
	usage, err := provider.Stream(r.Context(), call, func(delta string) error {
		if out.Len() == 0 {
			t.FirstTokenMs = msSince(started)
		}
		out.WriteString(delta)
		return send(map[string]string{"delta": delta})
	})
	t.UpstreamMs = msSince(started)
	if err != nil && out.Len() == 0 {
		t.ErrorCode = "upstream_error"
		t.UpstreamErr = upstreamDetail(err)
		_ = send(map[string]apiError{"error": {
			Code: "upstream_error", Message: "The AI service is not responding. Try again.", RequestID: t.RequestID,
		}})
		return
	}
	_ = send(map[string]any{"done": true, "usage": record(usage, out.String())})
}

type runRequest struct {
	Capability string          `json:"capability"`
	Input      json.RawMessage `json:"input"`
}

// run serves the structured capabilities (notes, outputs, subject states,
// briefs): the server builds the prompts and returns checked results.
func (s *Server) run(w http.ResponseWriter, r *http.Request, account store.Account) {
	var req runRequest
	if !readJSON(w, r, &req) {
		return
	}
	feature, err := capabilities.Feature(req.Capability, req.Input)
	if err != nil {
		writeError(w, http.StatusBadRequest, "bad_request", err.Error())
		return
	}
	if len([]rune(string(req.Input))) > maxPromptRune {
		writeError(w, http.StatusRequestEntityTooLarge, "too_large", "This request is too long.")
		return
	}
	provider, model, ok := s.admit(w, r, account, feature)
	if !ok {
		return
	}
	call := func(ctx context.Context, req llm.Request) (string, llm.Usage, error) {
		req.Model = model
		return provider.Complete(ctx, req)
	}
	t := traceOf(r)
	started := time.Now()
	result, usage, err := capabilities.Run(r.Context(), call, req.Capability, req.Input)
	t.UpstreamMs = msSince(started)
	t.InputTokens, t.OutputTokens = usage.InputTokens, usage.OutputTokens
	if usage.InputTokens > 0 || usage.OutputTokens > 0 {
		ctx := context.WithoutCancel(r.Context())
		if err := s.Store.AddUsage(ctx, account.ID, store.Period(s.now()), feature, usage.InputTokens, usage.OutputTokens); err != nil && s.Log != nil {
			s.Log.Error("usage not recorded", "request_id", t.RequestID, "err", err)
		}
	}
	switch {
	case errors.Is(err, capabilities.ErrBadInput):
		writeError(w, http.StatusBadRequest, "bad_request", err.Error())
		return
	case errors.Is(err, capabilities.ErrBadReply):
		writeError(w, http.StatusBadGateway, "bad_reply", "The AI service returned an unusable answer. Try again.")
		return
	case err != nil:
		s.upstreamFailed(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"result": result,
		"usage":  usageJSON{InputTokens: usage.InputTokens, OutputTokens: usage.OutputTokens},
	})
}

// admit checks that account may use feature now (plan, monthly allowance,
// rate limit) and returns the model serving it; it writes the error
// otherwise.
func (s *Server) admit(w http.ResponseWriter, r *http.Request, account store.Account, feature string) (llm.Provider, string, bool) {
	t := traceOf(r)
	t.Feature = feature
	planName, plan := s.plan(account)
	if !plan.Includes(feature) {
		writeError(w, http.StatusForbidden, "upgrade_required", "This feature is part of VoxBar Pro.")
		return nil, "", false
	}
	used, err := s.Store.Usage(r.Context(), account.ID, store.Period(s.now()))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal", "Something went wrong.")
		return nil, "", false
	}
	if plan.MonthlyTokens > 0 && used.Tokens() >= plan.MonthlyTokens {
		writeError(w, http.StatusTooManyRequests, "quota_exceeded", "You've used this month's AI allowance.")
		return nil, "", false
	}
	if !s.aiLimit.allow(account.ID, s.now()) {
		writeError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests. Try again in a minute.")
		return nil, "", false
	}
	providerName, model, ok := s.Config.Models.Route(feature, planName)
	t.Provider, t.Model = providerName, model
	provider := s.Providers[providerName]
	if !ok || provider == nil {
		writeError(w, http.StatusServiceUnavailable, "unavailable", "This feature is not available right now.")
		return nil, "", false
	}
	return provider, model, true
}

// upstreamFailed answers that the model failed; why goes in the request's
// log line.
func (s *Server) upstreamFailed(w http.ResponseWriter, r *http.Request, err error) {
	traceOf(r).UpstreamErr = upstreamDetail(err)
	writeError(w, http.StatusBadGateway, "upstream_error", "The AI service is not responding. Try again.")
}

// upstreamDetail is an upstream error for the log: one line, bounded.
func upstreamDetail(err error) string {
	msg := strings.Join(strings.Fields(err.Error()), " ")
	if len(msg) > 300 {
		msg = msg[:300]
	}
	return msg
}

// ---- billing ----

func (s *Server) checkout(w http.ResponseWriter, r *http.Request, account store.Account) {
	if s.Stripe == nil {
		writeError(w, http.StatusServiceUnavailable, "billing_unavailable", "Upgrades are not available yet.")
		return
	}
	customer := account.StripeCustomerID
	if customer == "" {
		var err error
		customer, err = s.Stripe.CreateCustomer(r.Context(), account.Email, account.ID)
		if err == nil {
			err = s.Store.SetStripeCustomer(r.Context(), account.ID, customer)
		}
		if err != nil {
			writeError(w, http.StatusBadGateway, "billing_error", "Checkout is not available right now.")
			return
		}
	}
	url, err := s.Stripe.CheckoutURL(r.Context(), customer, account.ID, s.Config.Stripe.PriceID,
		s.Config.PublicURL+"/upgraded", s.Config.PublicURL+"/pricing")
	if err != nil {
		writeError(w, http.StatusBadGateway, "billing_error", "Checkout is not available right now.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"url": url})
}

func (s *Server) portal(w http.ResponseWriter, r *http.Request, account store.Account) {
	if s.Stripe == nil || account.StripeCustomerID == "" {
		writeError(w, http.StatusNotFound, "no_subscription", "There is no subscription to manage.")
		return
	}
	url, err := s.Stripe.PortalURL(r.Context(), account.StripeCustomerID, s.Config.PublicURL)
	if err != nil {
		writeError(w, http.StatusBadGateway, "billing_error", "The billing page is not available right now.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"url": url})
}

func (s *Server) webhook(w http.ResponseWriter, r *http.Request) {
	if s.Stripe == nil {
		w.WriteHeader(http.StatusNotFound)
		return
	}
	payload, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<20))
	if err != nil {
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	event, err := s.Stripe.ParseWebhook(payload, r.Header.Get("Stripe-Signature"), s.now())
	if err != nil {
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	obj := event.Data.Object
	ctx := r.Context()
	switch event.Type {
	case "checkout.session.completed":
		if obj.ClientReferenceID != "" {
			if obj.Customer != "" {
				_ = s.Store.SetStripeCustomer(ctx, obj.ClientReferenceID, obj.Customer)
			}
			err = s.Store.SetPlan(ctx, obj.ClientReferenceID, "pro", nil)
		}
	case "customer.subscription.created", "customer.subscription.updated", "customer.subscription.deleted":
		var account store.Account
		account, err = s.Store.AccountByStripeCustomer(ctx, obj.Customer)
		if err == nil {
			if event.Type != "customer.subscription.deleted" && billing.SubscriptionActive(obj.Status) {
				var expires *time.Time
				if obj.CurrentPeriodEnd > 0 {
					// A day of grace for renewal to go through.
					t := time.Unix(obj.CurrentPeriodEnd, 0).Add(24 * time.Hour).UTC()
					expires = &t
				}
				err = s.Store.SetPlan(ctx, account.ID, "pro", expires)
			} else {
				err = s.Store.SetPlan(ctx, account.ID, "free", nil)
			}
		}
	}
	if err != nil && !errors.Is(err, store.ErrNotFound) {
		// Stripe retries failed deliveries.
		s.metrics.webhooks.Inc(event.Type, "failed")
		traceOf(r).UpstreamErr = err.Error()
		w.WriteHeader(http.StatusInternalServerError)
		return
	}
	s.metrics.webhooks.Inc(event.Type, "ok")
	w.WriteHeader(http.StatusOK)
}

// ---- rate limiting ----

// limiter allows n requests per key per window (fixed windows).
type limiter struct {
	mu     sync.Mutex
	n      int
	window time.Duration
	counts map[string]*bucket
}

type bucket struct {
	start time.Time
	count int
}

func newLimiter(n int, window time.Duration) *limiter {
	return &limiter{n: n, window: window, counts: map[string]*bucket{}}
}

func (l *limiter) allow(key string, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if len(l.counts) > 100_000 {
		for k, b := range l.counts {
			if now.Sub(b.start) >= l.window {
				delete(l.counts, k)
			}
		}
	}
	b := l.counts[key]
	if b == nil || now.Sub(b.start) >= l.window {
		l.counts[key] = &bucket{start: now, count: 1}
		return true
	}
	if b.count >= l.n {
		return false
	}
	b.count++
	return true
}
