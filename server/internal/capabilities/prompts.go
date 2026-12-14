// Package capabilities is VoxBar Cloud's AI: the structured jobs the app asks
// for (meeting notes, outputs such as a follow-up email or formal minutes,
// the state of a customer, course or project, a pre-meeting brief). The
// server owns the prompts, checks and repairs the model's JSON, and splits
// long transcripts, so the app sends meeting data and gets results back.
//
// The prompt text is in prompts.json; the app's own-key path uses a
// generated copy of the same file.
package capabilities

import (
	_ "embed"
	"encoding/json"
	"fmt"
	"strings"
)

//go:embed prompts.json
var promptsJSON []byte

// PromptsJSON is the prompt file, for tools that copy it into the app.
func PromptsJSON() []byte { return promptsJSON }

// Prompts is prompts.json.
type Prompts struct {
	Version  int               `json:"version"`
	Language map[string]string `json:"language"`
	Notes    struct {
		System         string            `json:"system"`
		Adaptive       string            `json:"adaptive"`
		Fixed          string            `json:"fixed"`
		Guidance       string            `json:"guidance"`
		PrepNotes      string            `json:"prep_notes"`
		UserNotes      string            `json:"user_notes"`
		Transcript     string            `json:"transcript"`
		Condensed      string            `json:"condensed"`
		NoTranscript   string            `json:"no_transcript"`
		Length         map[string]string `json:"length"`
		Rules          string            `json:"rules"`
		Outputs        string            `json:"outputs"`
		Subject        string            `json:"subject"`
		Shape          string            `json:"shape"`
		CondenseSystem string            `json:"condense_system"`
		CondenseUser   string            `json:"condense_user"`
	} `json:"notes"`
	Outputs []OutputSpec `json:"outputs"`
	Output  struct {
		System  string `json:"system"`
		Meeting string `json:"meeting"`
		Subject string `json:"subject"`
		Custom  string `json:"custom"`
		Task    string `json:"task"`
	} `json:"output"`
	SubjectState struct {
		System   string `json:"system"`
		User     string `json:"user"`
		Previous string `json:"previous"`
		Meetings string `json:"meetings"`
		Shape    string `json:"shape"`
	} `json:"subject_state"`
	PrepBrief struct {
		System string `json:"system"`
		User   string `json:"user"`
		None   string `json:"none"`
	} `json:"prep_brief"`
}

// OutputSpec is a built-in output: a document made from one meeting
// ("meeting") or from all the meetings of a subject ("subject").
type OutputSpec struct {
	ID          string   `json:"id"`
	Name        string   `json:"name"`
	Description string   `json:"description"`
	Scope       string   `json:"scope"`
	Kinds       []string `json:"kinds,omitempty"`
	Prompt      string   `json:"prompt"`
}

var prompts = mustParse(promptsJSON)

func mustParse(data []byte) Prompts {
	var p Prompts
	if err := json.Unmarshal(data, &p); err != nil {
		panic(fmt.Sprintf("capabilities: prompts.json: %v", err))
	}
	return p
}

// Output returns the built-in output with id.
func Output(id string) (OutputSpec, bool) {
	for _, o := range prompts.Outputs {
		if o.ID == id {
			return o, true
		}
	}
	return OutputSpec{}, false
}

// Outputs lists the built-in outputs.
func Outputs() []OutputSpec { return append([]OutputSpec(nil), prompts.Outputs...) }

// SubjectKinds are the kinds of subject a meeting can belong to.
var SubjectKinds = []string{"customer", "course", "project", "hiring", "research"}

func validKind(k string) bool {
	for _, known := range SubjectKinds {
		if k == known {
			return true
		}
	}
	return false
}

// languageDirective tells the model which language to write in: "auto"
// (the conversation's), "zh-CN", "zh-TW", or a language name or code.
func languageDirective(lang string) string {
	lang = strings.TrimSpace(lang)
	if lang == "" || strings.EqualFold(lang, "auto") {
		return prompts.Language["auto"]
	}
	if d, ok := prompts.Language[lang]; ok {
		return d
	}
	return fill(prompts.Language["other"], map[string]string{"language": lang})
}

// fill replaces {name} placeholders.
func fill(template string, values map[string]string) string {
	out := template
	for k, v := range values {
		out = strings.ReplaceAll(out, "{"+k+"}", v)
	}
	return out
}

// clock formats seconds as [mm:ss] or [h:mm:ss].
func clock(seconds float64) string {
	s := int(seconds)
	if s < 0 {
		s = 0
	}
	if s >= 3600 {
		return fmt.Sprintf("[%d:%02d:%02d]", s/3600, s/60%60, s%60)
	}
	return fmt.Sprintf("[%02d:%02d]", s/60, s%60)
}
