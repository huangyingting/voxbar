package store

import "time"

// Telemetry is one install's anonymous statistics for one week.
type Telemetry struct {
	Install     string    `json:"install"`
	PeriodStart string    `json:"period_start"` // 2006-01-02
	PeriodEnd   string    `json:"period_end"`
	App         string    `json:"app"`
	Platform    string    `json:"platform"`
	OS          string    `json:"os"`
	Arch        string    `json:"arch"`
	Lang        string    `json:"lang"`
	Preset      string    `json:"preset"`
	ReceivedAt  time.Time `json:"-"`

	// Counters: recordings, minutes, imports, segments, crashes, stalls.
	Counters map[string]int64 `json:"counters"`
	// RTF is the decode real-time factor per speech model.
	RTF map[string]float64 `json:"rtf"`
	// Ops counts traced operations ("cloud-ai/chat ask") by outcome.
	Ops map[string]OpCount `json:"ops"`
	// Errors counts errors by code.
	Errors map[string]int64 `json:"errors"`
}

// OpCount is how often an operation succeeded and failed.
type OpCount struct {
	OK     int64 `json:"ok"`
	Failed int64 `json:"failed"`
}
