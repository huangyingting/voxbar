package capabilities

import (
	"context"
	"fmt"
	"regexp"
	"strings"
	"sync"

	"github.com/huangyingting/voxbar/server/internal/llm"
)

// Line is one transcript line.
type Line struct {
	T       float64 `json:"t"` // seconds from the start
	Speaker string  `json:"speaker"`
	Text    string  `json:"text"`
}

// Format is a pinned notes format; without one the notes follow the topics.
type Format struct {
	Name     string   `json:"name"`
	Sections []string `json:"sections"`
	Guidance string   `json:"guidance"`
}

// OutputRef is an output the notes may suggest.
type OutputRef struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Description string `json:"description"`
}

// Subject is what a meeting is about: a customer, course, project, hiring
// role or research study.
type Subject struct {
	Name string `json:"name"`
	Kind string `json:"kind"`
}

// NotesInput is a meeting to write notes for.
type NotesInput struct {
	Title      string      `json:"title"`
	Date       string      `json:"date"`     // YYYY-MM-DD, for relative due dates
	Language   string      `json:"language"` // "auto", "zh-CN", "zh-TW", or a language
	Length     string      `json:"length"`   // concise, balanced, detailed
	Format     *Format     `json:"format"`
	UserNotes  string      `json:"user_notes"`
	PrepNotes  string      `json:"prep_notes"`
	Transcript []Line      `json:"transcript"`
	Outputs    []OutputRef `json:"outputs"`
	Subjects   []Subject   `json:"subjects"`
}

// Section is a titled list of points.
type Section struct {
	Title   string   `json:"title"`
	Bullets []string `json:"bullets"`
}

// KeyFact is a detail worth finding again, with when it was said.
type KeyFact struct {
	Text string  `json:"text"`
	T    float64 `json:"t"`
}

// ActionItem is a commitment.
type ActionItem struct {
	Title string `json:"title"`
	Owner string `json:"owner"`
	Due   string `json:"due"` // YYYY-MM-DD or empty
}

// Suggestion is an output worth producing next.
type Suggestion struct {
	ID     string `json:"id"`
	Reason string `json:"reason"`
}

// Notes are the meeting notes.
type Notes struct {
	Overview         string       `json:"overview"`
	Sections         []Section    `json:"sections"`
	KeyFacts         []KeyFact    `json:"key_facts"`
	Decisions        []string     `json:"decisions"`
	ActionItems      []ActionItem `json:"action_items"`
	OpenQuestions    []string     `json:"open_questions"`
	Topics           []string     `json:"topics"`
	SuggestedOutputs []Suggestion `json:"suggested_outputs"`
	Subject          *Subject     `json:"subject"`
}

const (
	// A transcript up to this long goes to the model whole; a longer one is
	// condensed part by part first, so nothing in the middle is cut.
	notesSinglePassChars = 90_000
	notesPartChars       = 45_000
	notesMaxTokens       = 16_000
	condenseMaxTokens    = 6_000
)

// RunNotes writes the notes of a meeting.
func RunNotes(ctx context.Context, call Caller, in NotesInput) (Notes, llm.Usage, error) {
	var usage llm.Usage
	if len(in.Transcript) == 0 && strings.TrimSpace(in.UserNotes) == "" {
		return Notes{}, usage, fmt.Errorf("%w: nothing to write notes from", ErrBadInput)
	}
	p := prompts.Notes
	lines := TranscriptLines(in.Transcript)
	size := 0
	for _, l := range lines {
		size += len(l) + 1
	}

	var evidence string
	switch {
	case len(lines) == 0:
		evidence = p.NoTranscript
	case size <= notesSinglePassChars:
		evidence = p.Transcript + "\n" + strings.Join(lines, "\n")
	default:
		condensed, err := condense(ctx, call, in.Title, lines, &usage)
		if err != nil {
			return Notes{}, usage, err
		}
		evidence = p.Condensed + "\n\n" + condensed
	}
	system, user := NotesPrompt(in, evidence)
	obj, err := askJSON(ctx, call, system, user, notesMaxTokens, &usage)
	if err != nil {
		return Notes{}, usage, err
	}
	return readNotes(obj, in), usage, nil
}

// TranscriptLines are the transcript as "[mm:ss] Speaker: text" lines.
func TranscriptLines(transcript []Line) []string {
	lines := make([]string, 0, len(transcript))
	for _, l := range transcript {
		text := strings.TrimSpace(l.Text)
		if text == "" {
			continue
		}
		lines = append(lines, fmt.Sprintf("%s %s: %s", clock(l.T), strings.TrimSpace(l.Speaker), text))
	}
	return lines
}

// NotesPrompt is the notes request for a meeting whose transcript is given
// as evidence (whole, condensed, or the no-transcript note).
func NotesPrompt(in NotesInput, evidence string) (system, user string) {
	p := prompts.Notes
	length := p.Length[in.Length]
	if length == "" {
		length = p.Length["balanced"]
	}
	parts := []string{fmt.Sprintf("Meeting: %s (%s)", in.Title, in.Date)}
	if f := in.Format; f != nil && len(f.Sections) > 0 {
		parts = append(parts, fill(p.Fixed, map[string]string{
			"name":     f.Name,
			"sections": strings.Join(f.Sections, ", "),
		}))
		if g := strings.TrimSpace(f.Guidance); g != "" {
			parts = append(parts, fill(p.Guidance, map[string]string{"guidance": g}))
		}
	} else {
		parts = append(parts, p.Adaptive)
	}
	if n := strings.TrimSpace(in.PrepNotes); n != "" {
		parts = append(parts, p.PrepNotes+"\n"+n)
	}
	if n := strings.TrimSpace(in.UserNotes); n != "" {
		parts = append(parts, p.UserNotes+"\n"+n)
	}
	parts = append(parts, evidence, length+" "+p.Rules)
	if len(in.Outputs) > 0 {
		var list []string
		for _, o := range in.Outputs {
			list = append(list, fmt.Sprintf("- %s: %s (%s)", o.ID, o.Name, o.Description))
		}
		parts = append(parts, p.Outputs+"\n"+strings.Join(list, "\n"))
	}
	subjectHint := p.Subject
	if len(in.Subjects) > 0 {
		var list []string
		for _, s := range in.Subjects {
			list = append(list, fmt.Sprintf("- %s (%s)", s.Name, s.Kind))
		}
		subjectHint += "\n" + strings.Join(list, "\n")
	} else {
		subjectHint += " (none yet)"
	}
	parts = append(parts, subjectHint, p.Shape)
	return p.System + " " + languageDirective(in.Language), strings.Join(parts, "\n\n")
}

// condense turns each part of a long transcript into dense notes, a few
// parts at a time.
func condense(ctx context.Context, call Caller, title string, lines []string, usage *llm.Usage) (string, error) {
	var chunks []string
	var b strings.Builder
	for _, l := range lines {
		if b.Len()+len(l) > notesPartChars && b.Len() > 0 {
			chunks = append(chunks, b.String())
			b.Reset()
		}
		b.WriteString(l)
		b.WriteByte('\n')
	}
	if b.Len() > 0 {
		chunks = append(chunks, b.String())
	}
	out := make([]string, len(chunks))
	errs := make([]error, len(chunks))
	usages := make([]llm.Usage, len(chunks))
	sem := make(chan struct{}, 4)
	var wg sync.WaitGroup
	for i, chunk := range chunks {
		wg.Add(1)
		go func() {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			user := fill(prompts.Notes.CondenseUser, map[string]string{
				"part": fmt.Sprint(i + 1), "parts": fmt.Sprint(len(chunks)), "title": title,
			}) + "\n" + chunk
			text, u, err := call(ctx, llm.Request{
				Messages:  messages(prompts.Notes.CondenseSystem, user),
				MaxTokens: condenseMaxTokens,
			})
			usages[i], errs[i] = u, err
			out[i] = fmt.Sprintf("Part %d:\n%s", i+1, strings.TrimSpace(text))
		}()
	}
	wg.Wait()
	for i := range chunks {
		addUsage(usage, usages[i])
		if errs[i] != nil {
			return "", errs[i]
		}
	}
	return strings.Join(out, "\n\n"), nil
}

var isoDate = regexp.MustCompile(`^\d{4}-\d{2}-\d{2}`)

// readNotes reads the model's notes into the documented shape: missing parts
// are empty, suggestions are limited to the offered outputs, and a subject
// needs a name and a known kind.
func readNotes(obj map[string]any, in NotesInput) Notes {
	n := Notes{
		Overview:      str(obj["overview"]),
		Sections:      []Section{},
		KeyFacts:      []KeyFact{},
		Decisions:     strs(obj["decisions"]),
		ActionItems:   []ActionItem{},
		OpenQuestions: strs(obj["open_questions"]),
		Topics:        strs(obj["topics"]),
	}
	if len(n.Topics) > 5 {
		n.Topics = n.Topics[:5]
	}
	sections, _ := obj["sections"].([]any)
	for _, s := range sections {
		m, ok := s.(map[string]any)
		if !ok {
			continue
		}
		bullets := strs(m["bullets"])
		if len(bullets) == 0 {
			bullets = strs(m["points"])
		}
		if title := str(m["title"]); title != "" && len(bullets) > 0 {
			n.Sections = append(n.Sections, Section{Title: title, Bullets: bullets})
		}
	}
	facts, _ := obj["key_facts"].([]any)
	for _, f := range facts {
		switch t := f.(type) {
		case map[string]any:
			if text := str(t["text"]); text != "" {
				n.KeyFacts = append(n.KeyFacts, KeyFact{Text: text, T: num(t["t"])})
			}
		case string:
			if text := strings.TrimSpace(t); text != "" {
				n.KeyFacts = append(n.KeyFacts, KeyFact{Text: text})
			}
		}
	}
	items, _ := obj["action_items"].([]any)
	for _, a := range items {
		switch t := a.(type) {
		case map[string]any:
			if title := str(t["title"]); title != "" {
				due := str(t["due"])
				if !isoDate.MatchString(due) {
					due = ""
				} else {
					due = due[:10]
				}
				n.ActionItems = append(n.ActionItems, ActionItem{Title: title, Owner: str(t["owner"]), Due: due})
			}
		case string:
			if title := strings.TrimSpace(t); title != "" {
				n.ActionItems = append(n.ActionItems, ActionItem{Title: title})
			}
		}
	}
	offered := map[string]bool{}
	for _, o := range in.Outputs {
		offered[o.ID] = true
	}
	seen := map[string]bool{}
	suggestions, _ := obj["suggested_outputs"].([]any)
	for _, s := range suggestions {
		var id, reason string
		switch t := s.(type) {
		case map[string]any:
			id, reason = str(t["id"]), str(t["reason"])
		case string:
			id = strings.TrimSpace(t)
		}
		if offered[id] && !seen[id] && len(n.SuggestedOutputs) < 3 {
			seen[id] = true
			n.SuggestedOutputs = append(n.SuggestedOutputs, Suggestion{ID: id, Reason: reason})
		}
	}
	if n.SuggestedOutputs == nil {
		n.SuggestedOutputs = []Suggestion{}
	}
	if s, ok := obj["subject"].(map[string]any); ok {
		name, kind := str(s["name"]), strings.ToLower(str(s["kind"]))
		if name != "" && validKind(kind) {
			// The existing subject's exact name, when the model wrote it
			// differently.
			for _, known := range in.Subjects {
				if strings.EqualFold(known.Name, name) {
					name = known.Name
				}
			}
			n.Subject = &Subject{Name: name, Kind: kind}
		}
	}
	return n
}
