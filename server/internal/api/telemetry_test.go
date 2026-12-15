package api

import (
	"net/http"
	"testing"
	"time"
)

func telemetryBody() map[string]any {
	return map[string]any{
		"install":      "7c9e6679-7425-40de-944b-e07fc1f90ae7",
		"period_start": "2026-12-08",
		"period_end":   "2026-12-15",
		"app":          "1.4.57",
		"platform":     "macos",
		"os":           "15.1",
		"arch":         "arm64",
		"lang":         "zh",
		"preset":       "light",
		"counters":     map[string]int64{"recordings_started": 4, "recordings_failed": 1, "recorded_minutes": 95},
		"rtf":          map[string]float64{"sensevoice-small-int8": 0.08},
		"ops":          map[string]any{"cloud-ai/chat ask": map[string]int64{"ok": 9, "failed": 1}},
		"errors":       map[string]int64{"upstream_error": 1},
	}
}

func TestTelemetryIsKeptPerInstallAndWeek(t *testing.T) {
	h := newHarness(t)
	if status, body := h.do("POST", "/v1/telemetry", "", telemetryBody()); status != http.StatusNoContent {
		t.Fatalf("send: %d %v", status, body)
	}
	// The same week sent again replaces it.
	again := telemetryBody()
	again["counters"] = map[string]int64{"recordings_started": 6}
	h.do("POST", "/v1/telemetry", "", again)
	got, err := h.store.TelemetrySince(t.Context(), time.Time{})
	if err != nil || len(got) != 1 || got[0].Counters["recordings_started"] != 6 || got[0].RTF["sensevoice-small-int8"] != 0.08 {
		t.Fatalf("stored %+v %v", got, err)
	}
}

func TestTelemetryRefusesWhatItDoesntExpect(t *testing.T) {
	h := newHarness(t)
	for name, change := range map[string]func(map[string]any){
		"unknown field":   func(b map[string]any) { b["email"] = "ada@example.com" },
		"unknown counter": func(b map[string]any) { b["counters"] = map[string]int64{"note_titles": 1} },
		"negative count":  func(b map[string]any) { b["counters"] = map[string]int64{"imports": -1} },
		"free text label": func(b map[string]any) { b["app"] = "1.4 <script>" },
		"bad install":     func(b map[string]any) { b["install"] = "ada" },
		"bad op":          func(b map[string]any) { b["ops"] = map[string]any{"Meeting with Ada": map[string]int64{"ok": 1}} },
		"no platform":     func(b map[string]any) { b["platform"] = "" },
	} {
		body := telemetryBody()
		change(body)
		if status, resp := h.do("POST", "/v1/telemetry", "", body); status != http.StatusBadRequest || errorCode(resp) != "bad_request" {
			t.Fatalf("%s: %d %v", name, status, resp)
		}
	}
	if got, _ := h.store.TelemetrySince(t.Context(), time.Time{}); len(got) != 0 {
		t.Fatalf("stored %+v", got)
	}
}
