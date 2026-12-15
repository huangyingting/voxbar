package api

import (
	"context"
	"net/http"
	"strings"
	"testing"
)

func TestProblemReportsAreKeptWithAReference(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()

	// Signed out: kept without an account.
	resp, body := h.send("POST", "/v1/feedback", "", map[string]string{
		"message": "Transcription stopped after ten minutes.",
		"contact": "ada@example.com",
		"report":  "=== VoxBar Diagnostic Report ===\nPlatform: macos",
	}, map[string]string{"X-VoxBar-Client": "voxbar/1.4.57 (macos 15.1; arm64; en)"})
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("send: %d %v", resp.StatusCode, body)
	}
	ref, _ := body["reference"].(string)
	if !strings.HasPrefix(ref, "FB-") || len(ref) != 11 {
		t.Fatalf("reference %q", ref)
	}
	f, err := h.store.FeedbackByRef(ctx, ref)
	if err != nil || f.AccountID != "" || f.Contact != "ada@example.com" ||
		f.Client != "voxbar/1.4.57 (macos 15.1; arm64; en)" || !strings.Contains(f.Report, "Platform: macos") {
		t.Fatalf("stored %+v %v", f, err)
	}

	// Signed in: tied to the account, and deleted with it.
	token := h.signup("bo@example.com")["access_token"].(string)
	_, body = h.send("POST", "/v1/feedback", token, map[string]string{"message": "Summary failed (ref 3f9a1c2b)"}, nil)
	f, err = h.store.FeedbackByRef(ctx, body["id"].(string))
	if err != nil || f.AccountID == "" {
		t.Fatalf("signed in: %+v %v", f, err)
	}
	if status, _ := h.do("DELETE", "/v1/account", token, nil); status != http.StatusNoContent {
		t.Fatalf("delete: %d", status)
	}
	if _, err := h.store.FeedbackByRef(ctx, body["id"].(string)); err == nil {
		t.Fatal("the deleted account's report is still kept")
	}
}

func TestProblemReportsAreBounded(t *testing.T) {
	h := newHarness(t)
	for _, c := range []struct {
		body   map[string]string
		status int
		code   string
	}{
		{map[string]string{"message": "  "}, http.StatusBadRequest, "empty"},
		{map[string]string{"message": strings.Repeat("a", maxFeedbackRunes+1)}, http.StatusRequestEntityTooLarge, "too_large"},
		{map[string]string{"message": "x", "report": strings.Repeat("r", maxReportBytes+1)}, http.StatusRequestEntityTooLarge, "too_large"},
	} {
		if status, body := h.do("POST", "/v1/feedback", "", c.body); status != c.status || errorCode(body) != c.code {
			t.Fatalf("%v: %d %v", c.code, status, body)
		}
	}
	// A few per IP in ten minutes (the rejected ones above count too).
	var last int
	for i := 0; i < 5; i++ {
		last, _ = h.do("POST", "/v1/feedback", "", map[string]string{"message": "hi"})
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("not rate limited: %d", last)
	}
}
