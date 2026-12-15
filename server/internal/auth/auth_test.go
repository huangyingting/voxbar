package auth

import (
	"encoding/base64"
	"strings"
	"testing"
	"time"
)

func tokens(now time.Time) Tokens {
	return Tokens{Secret: []byte("test-secret"), TTL: time.Hour, Now: func() time.Time { return now }}
}

func TestAccessTokenRoundTrip(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	tok := tokens(now)
	id, err := tok.Verify(tok.Issue("acct-1"))
	if err != nil || id != "acct-1" {
		t.Fatalf("Verify = %q, %v; want acct-1", id, err)
	}
}

func TestAccessTokenRejections(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	issued := tokens(now).Issue("acct-1")
	parts := strings.Split(issued, ".")
	forged := base64.RawURLEncoding.EncodeToString([]byte(`{"sub":"admin","iat":1800000000,"exp":1900000000}`))
	none := base64.RawURLEncoding.EncodeToString([]byte(`{"alg":"none","typ":"JWT"}`))

	cases := map[string]struct {
		tok   Tokens
		token string
	}{
		"expired":           {tokens(now.Add(time.Hour)), issued},
		"other secret":      {Tokens{Secret: []byte("other"), TTL: time.Hour, Now: func() time.Time { return now }}, issued},
		"tampered claims":   {tokens(now), parts[0] + "." + forged + "." + parts[2]},
		"alg none":          {tokens(now), none + "." + parts[1] + "."},
		"missing signature": {tokens(now), parts[0] + "." + parts[1]},
		"empty":             {tokens(now), ""},
		"garbage":           {tokens(now), "a.b.c"},
	}
	for name, c := range cases {
		if id, err := c.tok.Verify(c.token); err == nil {
			t.Errorf("%s: accepted (account %q)", name, id)
		}
	}
}

func TestPasswords(t *testing.T) {
	h, err := HashPassword("correct horse")
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(h, "correct horse") {
		t.Fatal("hash contains the password")
	}
	if !CheckPassword(h, "correct horse") || CheckPassword(h, "wrong horse") {
		t.Fatal("CheckPassword gave the wrong answer")
	}
}

func TestRefreshTokensAreStoredHashed(t *testing.T) {
	a, ha := NewRefreshToken()
	b, _ := NewRefreshToken()
	if a == b {
		t.Fatal("two refresh tokens are equal")
	}
	if ha == a || ha != HashRefreshToken(a) || len(ha) != 64 {
		t.Fatalf("hash %q of %q", ha, a)
	}
}
