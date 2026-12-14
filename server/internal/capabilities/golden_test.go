package capabilities

import (
	"encoding/json"
	"flag"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

var update = flag.Bool("update", false, "rewrite testdata/prompts_golden.json")

// goldenCase is one request and the exact prompts it must produce. The app's
// own-key path (test/ai_capabilities_test.dart) checks the same file, so
// both build identical prompts.
type goldenCase struct {
	Name       string          `json:"name"`
	Capability string          `json:"capability"`
	Input      json.RawMessage `json:"input"`
	System     string          `json:"system"`
	User       string          `json:"user"`
}

func goldenPrompt(t *testing.T, c goldenCase) (string, string) {
	t.Helper()
	switch c.Capability {
	case CapNotes:
		var in NotesInput
		if err := json.Unmarshal(c.Input, &in); err != nil {
			t.Fatal(err)
		}
		lines := TranscriptLines(in.Transcript)
		evidence := prompts.Notes.NoTranscript
		if len(lines) > 0 {
			evidence = prompts.Notes.Transcript + "\n" + strings.Join(lines, "\n")
		}
		return NotesPrompt(in, evidence)
	case CapOutput:
		var in OutputInput
		_ = json.Unmarshal(c.Input, &in)
		s, u, err := OutputPrompt(in)
		if err != nil {
			t.Fatal(err)
		}
		return s, u
	case CapSubjectState:
		var in SubjectStateInput
		_ = json.Unmarshal(c.Input, &in)
		s, u, err := SubjectStatePrompt(in)
		if err != nil {
			t.Fatal(err)
		}
		return s, u
	case CapPrepBrief:
		var in PrepBriefInput
		_ = json.Unmarshal(c.Input, &in)
		s, u, err := PrepBriefPrompt(in)
		if err != nil {
			t.Fatal(err)
		}
		return s, u
	}
	t.Fatalf("unknown capability %s", c.Capability)
	return "", ""
}

func TestPromptsMatchGolden(t *testing.T) {
	path := filepath.Join("testdata", "prompts_golden.json")
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var cases []goldenCase
	if err := json.Unmarshal(data, &cases); err != nil {
		t.Fatal(err)
	}
	for i, c := range cases {
		system, user := goldenPrompt(t, c)
		if *update {
			cases[i].System, cases[i].User = system, user
			continue
		}
		if system != c.System || user != c.User {
			t.Errorf("%s: prompt changed; run go test ./internal/capabilities -run Golden -update\n--- got user ---\n%s", c.Name, user)
		}
	}
	if *update {
		out, _ := json.MarshalIndent(cases, "", "  ")
		if err := os.WriteFile(path, append(out, '\n'), 0o644); err != nil {
			t.Fatal(err)
		}
	}
}
