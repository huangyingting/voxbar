package api

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/huangyingting/voxbar/server/internal/store"
)

func TestServiceStatusComesFromTheStoreAndFollowsIt(t *testing.T) {
	h := newHarness(t)
	if status, body := h.do("GET", "/v1/status", "", nil); status != http.StatusOK || body["notice"] != nil || body["min_app_version"] != "" {
		t.Fatalf("nothing set: %d %v", status, body)
	}

	set := func(st store.ServiceStatus) {
		if err := h.store.SetServiceStatus(context.Background(), st); err != nil {
			t.Fatal(err)
		}
		h.now = h.now.Add(10 * time.Second) // past the re-read interval
	}
	set(store.ServiceStatus{NoticeLevel: "warning", NoticeEN: "AI is slow right now.", NoticeZH: "AI 当前较慢。", MinAppVersion: "1.4.60"})
	_, body := h.do("GET", "/v1/status", "", nil)
	notice, _ := body["notice"].(map[string]any)
	if notice["en"] != "AI is slow right now." || notice["level"] != "warning" || body["min_app_version"] != "1.4.60" {
		t.Fatalf("status: %v", body)
	}
	// Changed: the next request after a few seconds sees it, without a restart.
	set(store.ServiceStatus{MinAppVersion: "1.4.61"})
	if _, body := h.do("GET", "/v1/status", "", nil); body["notice"] != nil || body["min_app_version"] != "1.4.61" {
		t.Fatalf("changed: %v", body)
	}
}

func TestAppsOlderThanTheMinimumAreAskedToUpdate(t *testing.T) {
	h := newHarness(t)
	token := h.signup("ada@example.com")["access_token"].(string)
	if err := h.store.SetServiceStatus(context.Background(), store.ServiceStatus{MinAppVersion: "1.4.60"}); err != nil {
		t.Fatal(err)
	}
	h.now = h.now.Add(10 * time.Second) // past the re-read interval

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
