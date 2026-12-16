// Package store keeps accounts, refresh tokens and usage. Postgres in
// production; the in-memory store serves tests and local development.
package store

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"strings"
	"time"
)

var (
	ErrNotFound   = errors.New("not found")
	ErrEmailTaken = errors.New("email already registered")
	ErrAmbiguous  = errors.New("more than one match")
)

// Account is a VoxBar Cloud user.
type Account struct {
	ID               string
	Email            string
	PasswordHash     string
	Plan             string
	StripeCustomerID string
	// PlanExpiresAt is when a paid plan lapses (nil: no end, or free).
	PlanExpiresAt *time.Time
	CreatedAt     time.Time
}

// EffectivePlan is the plan in force at now: a lapsed paid plan is free.
func (a Account) EffectivePlan(now time.Time) string {
	if a.Plan == "" {
		return "free"
	}
	if a.Plan != "free" && a.PlanExpiresAt != nil && now.After(*a.PlanExpiresAt) {
		return "free"
	}
	return a.Plan
}

// Usage is one account's AI use in a billing period.
type Usage struct {
	InputTokens  int64
	OutputTokens int64
	Requests     int64
	ByFeature    map[string]int64 // total tokens per feature
}

// AccountStats is how VoxBar Cloud is used: accounts, plans, and AI use in
// a billing period.
type AccountStats struct {
	Accounts    int64
	NewAccounts int64            // created since the given time
	Plans       map[string]int64 // effective plan (a lapsed one is free)
	Active      int64            // accounts that used AI in the period
	Features    map[string]FeatureUse
}

// FeatureUse is one feature's AI use in a period.
type FeatureUse struct {
	Requests     int64
	InputTokens  int64
	OutputTokens int64
}

// Feedback is a problem report sent from the app.
type Feedback struct {
	ID string
	// AccountID is the sender's account when they were signed in.
	AccountID string
	// Client is the app's X-VoxBar-Client (version, platform).
	Client string
	// Contact is how the sender asked to be answered (optional).
	Contact string
	Message string
	// Report is the app's sanitized diagnostic report (optional).
	Report    string
	CreatedAt time.Time
}

// Reference is what the sender is told to quote: FB- and the ID's start.
func (f Feedback) Reference() string {
	if len(f.ID) < 8 {
		return "FB-" + strings.ToUpper(f.ID)
	}
	return "FB-" + strings.ToUpper(f.ID[:8])
}

// Tokens is the period's total token count.
func (u Usage) Tokens() int64 { return u.InputTokens + u.OutputTokens }

// Store is the persistence the API needs.
type Store interface {
	CreateAccount(ctx context.Context, email, passwordHash string) (Account, error)
	AccountByEmail(ctx context.Context, email string) (Account, error)
	AccountByID(ctx context.Context, id string) (Account, error)
	AccountByStripeCustomer(ctx context.Context, customerID string) (Account, error)
	SetStripeCustomer(ctx context.Context, accountID, customerID string) error
	SetPlan(ctx context.Context, accountID, plan string, expiresAt *time.Time) error
	// DeleteAccount removes the account with its tokens and usage.
	DeleteAccount(ctx context.Context, accountID string) error

	SaveRefreshToken(ctx context.Context, tokenHash, accountID string, expiresAt time.Time) error
	// ConsumeRefreshToken deletes a token and returns its account; a missing
	// or expired token is ErrNotFound.
	ConsumeRefreshToken(ctx context.Context, tokenHash string) (string, error)
	DeleteRefreshTokens(ctx context.Context, accountID string) error

	AddUsage(ctx context.Context, accountID, period, feature string, input, output int64) error
	Usage(ctx context.Context, accountID, period string) (Usage, error)

	// AddFeedback keeps a problem report (f.ID set by the caller).
	AddFeedback(ctx context.Context, f Feedback) error
	// ListFeedback returns up to limit reports, newest first.
	ListFeedback(ctx context.Context, limit int) ([]Feedback, error)
	// FeedbackByRef finds a report by its ID, its start or its reference
	// (FB-…); ErrAmbiguous when the start matches more than one.
	FeedbackByRef(ctx context.Context, ref string) (Feedback, error)

	// AccountStats sums up accounts (new since [since], plans at [now]) and
	// the AI use in [period].
	AccountStats(ctx context.Context, period string, since, now time.Time) (AccountStats, error)

	// AddTelemetry keeps an install's statistics for a week, replacing
	// what it sent for that week before.
	AddTelemetry(ctx context.Context, t Telemetry) error
	// TelemetrySince returns the reports received since [since].
	TelemetrySince(ctx context.Context, since time.Time) ([]Telemetry, error)

	// ServiceStatus is the notice and minimum app version the apps are
	// told; SetServiceStatus replaces it.
	ServiceStatus(ctx context.Context) (ServiceStatus, error)
	SetServiceStatus(ctx context.Context, s ServiceStatus) error

	// Ping checks the store answers (readiness).
	Ping(ctx context.Context) error
	Close()
}

// FeedbackPrefix is the ID start a reference (FB-1A2B3C4D, or the ID
// itself) stands for.
func FeedbackPrefix(ref string) string {
	ref = strings.TrimSpace(ref)
	if len(ref) > 3 && strings.EqualFold(ref[:3], "FB-") {
		ref = ref[3:]
	}
	return strings.ToLower(ref)
}

// Period is the billing period (calendar month, UTC) containing t.
func Period(t time.Time) string { return t.UTC().Format("2006-01") }

// NewID returns a random 128-bit identifier.
func NewID() string {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}
