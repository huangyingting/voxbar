// Package billing sells the Pro plan through Stripe Checkout and keeps the
// plan in step with the subscription through Stripe webhooks.
package billing

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

var ErrBadSignature = errors.New("bad webhook signature")

// Stripe is a minimal Stripe API client.
type Stripe struct {
	SecretKey     string
	WebhookSecret string
	BaseURL       string
	HTTP          *http.Client
}

func (s *Stripe) call(ctx context.Context, path string, form url.Values) (map[string]any, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, s.BaseURL+path,
		strings.NewReader(form.Encode()))
	if err != nil {
		return nil, err
	}
	req.SetBasicAuth(s.SecretKey, "")
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	client := s.HTTP
	if client == nil {
		client = &http.Client{Timeout: 30 * time.Second}
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	var out map[string]any
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&out); err != nil {
		return nil, err
	}
	if resp.StatusCode/100 != 2 {
		return nil, fmt.Errorf("stripe %s returned %d", path, resp.StatusCode)
	}
	return out, nil
}

// CreateCustomer creates the Stripe customer for an account.
func (s *Stripe) CreateCustomer(ctx context.Context, email, accountID string) (string, error) {
	out, err := s.call(ctx, "/v1/customers", url.Values{
		"email":                {email},
		"metadata[account_id]": {accountID},
	})
	if err != nil {
		return "", err
	}
	id, _ := out["id"].(string)
	return id, nil
}

// CheckoutURL starts a subscription checkout for priceID.
func (s *Stripe) CheckoutURL(ctx context.Context, customerID, accountID, priceID, successURL, cancelURL string) (string, error) {
	out, err := s.call(ctx, "/v1/checkout/sessions", url.Values{
		"mode":                    {"subscription"},
		"customer":                {customerID},
		"client_reference_id":     {accountID},
		"line_items[0][price]":    {priceID},
		"line_items[0][quantity]": {"1"},
		"success_url":             {successURL},
		"cancel_url":              {cancelURL},
	})
	if err != nil {
		return "", err
	}
	u, _ := out["url"].(string)
	return u, nil
}

// PortalURL opens the customer portal (change card, cancel, invoices).
func (s *Stripe) PortalURL(ctx context.Context, customerID, returnURL string) (string, error) {
	out, err := s.call(ctx, "/v1/billing_portal/sessions", url.Values{
		"customer":   {customerID},
		"return_url": {returnURL},
	})
	if err != nil {
		return "", err
	}
	u, _ := out["url"].(string)
	return u, nil
}

// Event is the part of a Stripe webhook event the server uses.
type Event struct {
	Type string `json:"type"`
	Data struct {
		Object struct {
			Customer          string `json:"customer"`
			ClientReferenceID string `json:"client_reference_id"`
			Status            string `json:"status"`
			CurrentPeriodEnd  int64  `json:"current_period_end"`
		} `json:"object"`
	} `json:"data"`
}

// ParseWebhook verifies the Stripe-Signature header and decodes the event.
func (s *Stripe) ParseWebhook(payload []byte, header string, now time.Time) (Event, error) {
	var ts int64
	var sigs []string
	for _, part := range strings.Split(header, ",") {
		k, v, _ := strings.Cut(strings.TrimSpace(part), "=")
		switch k {
		case "t":
			ts, _ = strconv.ParseInt(v, 10, 64)
		case "v1":
			sigs = append(sigs, v)
		}
	}
	if ts == 0 || len(sigs) == 0 || s.WebhookSecret == "" {
		return Event{}, ErrBadSignature
	}
	if d := now.Sub(time.Unix(ts, 0)); d > 5*time.Minute || d < -5*time.Minute {
		return Event{}, ErrBadSignature
	}
	mac := hmac.New(sha256.New, []byte(s.WebhookSecret))
	fmt.Fprintf(mac, "%d.", ts)
	mac.Write(payload)
	want := hex.EncodeToString(mac.Sum(nil))
	valid := false
	for _, sig := range sigs {
		if hmac.Equal([]byte(sig), []byte(want)) {
			valid = true
		}
	}
	if !valid {
		return Event{}, ErrBadSignature
	}
	var e Event
	err := json.Unmarshal(payload, &e)
	return e, err
}

// SubscriptionActive reports whether a subscription status grants Pro.
func SubscriptionActive(status string) bool {
	return status == "active" || status == "trialing" || status == "past_due"
}
