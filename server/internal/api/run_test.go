package api

import (
	"net/http"
	"strings"
	"testing"
)

func notesRequest() map[string]any {
	return map[string]any{
		"capability": "notes",
		"input": map[string]any{
			"title": "ACME call", "date": "2026-12-14", "language": "auto",
			"transcript": []map[string]any{{"t": 12, "speaker": "Maya", "text": "Budget is 12k."}},
			"outputs":    []map[string]any{{"id": "out_crm_update", "name": "CRM update", "description": "Deal fields"}},
		},
	}
}

func TestRunWritesCheckedNotesAndCountsUsage(t *testing.T) {
	h := newHarness(t)
	h.upstream.reply = `{"overview": "Budget agreed.", "key_facts": [{"text": "12k", "t": 12}],
		"suggested_outputs": [{"id": "out_crm_update", "reason": "deal"}, {"id": "bogus"}]}`
	token := h.signup("ada@example.com")["access_token"].(string)

	status, body := h.do("POST", "/v1/ai/run", token, notesRequest())
	if status != http.StatusOK {
		t.Fatalf("run: %d %v", status, body)
	}
	result := body["result"].(map[string]any)
	if result["overview"] != "Budget agreed." {
		t.Fatalf("result %v", result)
	}
	if got := result["suggested_outputs"].([]any); len(got) != 1 {
		t.Errorf("unoffered suggestions are dropped: %v", got)
	}
	if rf := h.upstream.bodies[0]["response_format"]; rf == nil {
		t.Error("notes ask the model for JSON")
	}
	messages := h.upstream.bodies[0]["messages"].([]any)
	if user := messages[1].(map[string]any)["content"].(string); !strings.Contains(user, "[00:12] Maya: Budget is 12k.") {
		t.Errorf("the server builds the prompt: %s", user)
	}
	_, account := h.do("GET", "/v1/account", token, nil)
	if used := account["usage"].(map[string]any)["tokens_used"].(float64); used != 150 {
		t.Errorf("usage %v", used)
	}
}

func TestRunGatesFeaturesAndInput(t *testing.T) {
	h := newHarness(t)
	h.upstream.reply = "# Doc"
	token := h.signup("ada@example.com")["access_token"].(string)
	meeting := []map[string]any{{"title": "Call", "date": "2026-12-14", "overview": "x"}}

	// Built-in outputs are free; the user's own skills are Pro; briefs too.
	status, body := h.do("POST", "/v1/ai/run", token, map[string]any{
		"capability": "output", "input": map[string]any{"id": "skill_followup_email", "meetings": meeting},
	})
	if status != http.StatusOK || body["result"].(map[string]any)["text"] != "# Doc" {
		t.Fatalf("output: %d %v", status, body)
	}
	status, body = h.do("POST", "/v1/ai/run", token, map[string]any{
		"capability": "output", "input": map[string]any{"id": "mine", "instructions": "Haiku", "meetings": meeting},
	})
	if status != http.StatusForbidden || errorCode(body) != "upgrade_required" {
		t.Fatalf("custom skill on free: %d %v", status, body)
	}
	status, body = h.do("POST", "/v1/ai/run", token, map[string]any{
		"capability": "prep_brief", "input": map[string]any{"title": "Weekly"},
	})
	if status != http.StatusForbidden {
		t.Fatalf("brief on free: %d %v", status, body)
	}

	status, body = h.do("POST", "/v1/ai/run", token, map[string]any{"capability": "teleport", "input": map[string]any{}})
	if status != http.StatusBadRequest {
		t.Fatalf("unknown capability: %d %v", status, body)
	}
	status, body = h.do("POST", "/v1/ai/run", token, map[string]any{
		"capability": "notes", "input": map[string]any{"title": "Empty"},
	})
	if status != http.StatusBadRequest {
		t.Fatalf("nothing to write notes from: %d %v", status, body)
	}
	status, _ = h.do("POST", "/v1/ai/run", "", notesRequest())
	if status != http.StatusUnauthorized {
		t.Fatalf("needs sign-in: %d", status)
	}
}

func TestRunReportsUnusableReplies(t *testing.T) {
	h := newHarness(t)
	h.upstream.reply = "no json here"
	token := h.signup("ada@example.com")["access_token"].(string)
	status, body := h.do("POST", "/v1/ai/run", token, notesRequest())
	if status != http.StatusBadGateway || errorCode(body) != "bad_reply" {
		t.Fatalf("bad reply: %d %v", status, body)
	}
	// Both attempts are counted.
	_, account := h.do("GET", "/v1/account", token, nil)
	if used := account["usage"].(map[string]any)["tokens_used"].(float64); used != 300 {
		t.Errorf("usage %v", used)
	}
}
