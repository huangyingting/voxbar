package billing

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"testing"
	"time"
)

func sign(secret string, ts int64, payload []byte) string {
	mac := hmac.New(sha256.New, []byte(secret))
	fmt.Fprintf(mac, "%d.", ts)
	mac.Write(payload)
	return hex.EncodeToString(mac.Sum(nil))
}

func TestParseWebhook(t *testing.T) {
	s := &Stripe{WebhookSecret: "whsec_test"}
	now := time.Unix(1_800_000_000, 0)
	payload := []byte(`{"type":"customer.subscription.updated","data":{"object":{"customer":"cus_1","status":"active","current_period_end":1800100000}}}`)
	good := fmt.Sprintf("t=%d,v1=%s", now.Unix(), sign("whsec_test", now.Unix(), payload))

	e, err := s.ParseWebhook(payload, good, now)
	if err != nil || e.Type != "customer.subscription.updated" || e.Data.Object.Customer != "cus_1" {
		t.Fatalf("valid event: %+v, %v", e, err)
	}
	// Stripe sends several v1 signatures while a secret is rolled.
	rolled := fmt.Sprintf("t=%d,v1=%s,v1=%s", now.Unix(), sign("whsec_old", now.Unix(), payload), sign("whsec_test", now.Unix(), payload))
	if _, err := s.ParseWebhook(payload, rolled, now); err != nil {
		t.Fatalf("rolled secret: %v", err)
	}

	old := now.Add(-6 * time.Minute).Unix()
	cases := map[string]struct {
		header  string
		payload []byte
		secret  string
	}{
		"wrong secret":      {fmt.Sprintf("t=%d,v1=%s", now.Unix(), sign("whsec_other", now.Unix(), payload)), payload, "whsec_test"},
		"changed payload":   {good, []byte(`{"type":"customer.subscription.deleted"}`), "whsec_test"},
		"replayed (old t)":  {fmt.Sprintf("t=%d,v1=%s", old, sign("whsec_test", old, payload)), payload, "whsec_test"},
		"no signature":      {fmt.Sprintf("t=%d", now.Unix()), payload, "whsec_test"},
		"no timestamp":      {"v1=" + sign("whsec_test", 0, payload), payload, "whsec_test"},
		"empty header":      {"", payload, "whsec_test"},
		"no secret on file": {good, payload, ""},
	}
	for name, c := range cases {
		s := &Stripe{WebhookSecret: c.secret}
		if _, err := s.ParseWebhook(c.payload, c.header, now); err != ErrBadSignature {
			t.Errorf("%s: err = %v, want ErrBadSignature", name, err)
		}
	}
}

func TestSubscriptionActive(t *testing.T) {
	for status, want := range map[string]bool{
		"active": true, "trialing": true, "past_due": true,
		"canceled": false, "unpaid": false, "incomplete": false, "": false,
	} {
		if got := SubscriptionActive(status); got != want {
			t.Errorf("%q: %v, want %v", status, got, want)
		}
	}
}
