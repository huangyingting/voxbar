package api

import (
	"net/http"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestServiceStatusComesFromItsFileAndFollowsIt(t *testing.T) {
	h := newHarness(t)
	if status, body := h.do("GET", "/v1/status", "", nil); status != http.StatusOK || body["notice"] != nil || body["min_app_version"] != "" {
		t.Fatalf("no file: %d %v", status, body)
	}

	path := filepath.Join(t.TempDir(), "status.json")
	h.srv.status.path = path
	write := func(text string, mod time.Time) {
		if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
			t.Fatal(err)
		}
		_ = os.Chtimes(path, mod, mod)
		h.now = h.now.Add(10 * time.Second) // past the re-read interval
	}
	write(`{"notice": {"level": "warning", "en": "AI is slow right now.", "zh": "AI 当前较慢。"}, "min_app_version": "1.4.60"}`,
		time.Unix(1000, 0))
	_, body := h.do("GET", "/v1/status", "", nil)
	notice, _ := body["notice"].(map[string]any)
	if notice["en"] != "AI is slow right now." || notice["level"] != "warning" || body["min_app_version"] != "1.4.60" {
		t.Fatalf("status: %v", body)
	}
	// Edited: the next request sees it, without a restart.
	write(`{"min_app_version": "1.4.61"}`, time.Unix(2000, 0))
	if _, body := h.do("GET", "/v1/status", "", nil); body["notice"] != nil || body["min_app_version"] != "1.4.61" {
		t.Fatalf("edited: %v", body)
	}
}

func TestAppsOlderThanTheMinimumAreAskedToUpdate(t *testing.T) {
	h := newHarness(t)
	token := h.signup("ada@example.com")["access_token"].(string)
	path := filepath.Join(t.TempDir(), "status.json")
	if err := os.WriteFile(path, []byte(`{"min_app_version": "1.4.60"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	h.srv.status.path = path

	for client, want := range map[string]int{
		"voxbar/1.4.57 (macos 15.1; arm64; en)": http.StatusUpgradeRequired,
		"":                                      http.StatusUpgradeRequired, // from before the header
		"voxbar/1.4.60 (linux 6; x64; zh)":      http.StatusOK,
		"voxbar/1.5.2 (windows 10; x64; en)":    http.StatusOK,
		"voxbar/dev (linux 6; x64; en)":         http.StatusOK,
	} {
		resp, body := h.send("POST", "/v1/ai/chat", token, chatBody("summary"),
			map[string]string{"X-VoxBar-Client": client})
		if resp.StatusCode != want {
			t.Fatalf("%q: %d %v", client, resp.StatusCode, body)
		}
		if want == http.StatusUpgradeRequired && errorCode(body) != "app_update_required" {
			t.Fatalf("%q: %v", client, body)
		}
	}
	// Signing out still works.
	if status, _ := h.do("POST", "/v1/auth/logout", "", map[string]string{"refresh_token": "x"}); status != http.StatusNoContent {
		t.Fatalf("logout: %d", status)
	}
}
