// Package store keeps accounts, refresh tokens and usage. Postgres in
// production; the in-memory store serves tests and local development.
package store

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"time"
)

var (
	ErrNotFound   = errors.New("not found")
	ErrEmailTaken = errors.New("email already registered")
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

	// Ping checks the store answers (readiness).
	Ping(ctx context.Context) error
	Close()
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
