package capabilities

import (
	"context"
	"fmt"
	"strings"

	"github.com/huangyingting/voxbar/server/internal/llm"
)

// MeetingDoc is a meeting as material for an output, a subject's state or
// a brief: its notes, and for a single meeting its transcript.
type MeetingDoc struct {
	Title         string       `json:"title"`
	Date          string       `json:"date"`
	Overview      string       `json:"overview"`
	Sections      []Section    `json:"sections"`
	KeyFacts      []KeyFact    `json:"key_facts"`
	Decisions     []string     `json:"decisions"`
	ActionItems   []ActionItem `json:"action_items"`
	OpenQuestions []string     `json:"open_questions"`
	UserNotes     string       `json:"user_notes"`
	Attendees     []string     `json:"attendees"`
	Transcript    []Line       `json:"transcript"`
}

// OutputInput asks for one output from a meeting, or from all the meetings
// of a subject.
type OutputInput struct {
	// ID is a built-in output (see prompts.json), or any id with
	// Instructions for the user's own skill.
	ID           string       `json:"id"`
	Instructions string       `json:"instructions"`
	Language     string       `json:"language"`
	Subject      *Subject     `json:"subject"`
	Meetings     []MeetingDoc `json:"meetings"`
}

// OutputResult is the document, in Markdown.
type OutputResult struct {
	Text string `json:"text"`
}

const (
	outputMaxTokens = 12_000
	// Transcript characters an output reads from one meeting.
	outputTranscriptChars = 100_000
	// Material characters for a subject's meetings (their notes, not
	// transcripts).
	subjectMaterialChars = 120_000
)

// IsBuiltInOutput reports whether id is a built-in output (the "output"
// feature); other ids are the user's own skills (the "skill" feature).
func IsBuiltInOutput(id string) bool {
	_, ok := Output(id)
	return ok
}

// OutputPrompt is the request for an output.
func OutputPrompt(in OutputInput) (system, user string, err error) {
	task := ""
	if spec, ok := Output(in.ID); ok {
		task = spec.Prompt
	} else if strings.TrimSpace(in.Instructions) != "" {
		task = fill(prompts.Output.Custom, map[string]string{"instructions": strings.TrimSpace(in.Instructions)})
	} else {
		return "", "", fmt.Errorf("%w: unknown output %q", ErrBadInput, in.ID)
	}
	if len(in.Meetings) == 0 {
		return "", "", fmt.Errorf("%w: no meetings", ErrBadInput)
	}
	var material string
	if len(in.Meetings) == 1 && in.Subject == nil {
		material = meetingMaterial(in.Meetings[0], outputTranscriptChars)
	} else {
		material = subjectMaterial(in.Subject, in.Meetings, subjectMaterialChars)
	}
	return prompts.Output.System + " " + languageDirective(in.Language),
		material + "\n\n" + prompts.Output.Task + "\n" + task, nil
}

// RunOutput produces an output.
func RunOutput(ctx context.Context, call Caller, in OutputInput) (OutputResult, llm.Usage, error) {
	var usage llm.Usage
	system, user, err := OutputPrompt(in)
	if err != nil {
		return OutputResult{}, usage, err
	}
	text, u, err := call(ctx, llm.Request{Messages: messages(system, user), MaxTokens: outputMaxTokens})
	addUsage(&usage, u)
	if err != nil {
		return OutputResult{}, usage, err
	}
	text = strings.TrimSpace(stripFence(text))
	if text == "" {
		return OutputResult{}, usage, ErrBadReply
	}
	return OutputResult{Text: text}, usage, nil
}

// stripFence removes a ```markdown fence around the whole reply.
func stripFence(text string) string {
	t := strings.TrimSpace(text)
	if strings.HasPrefix(t, "```") && strings.HasSuffix(t, "```") {
		if nl := strings.Index(t, "\n"); nl > 0 {
			return strings.TrimSuffix(t[nl+1:], "```")
		}
	}
	return text
}

// meetingMaterial is one meeting: its notes, then as much transcript as
// fits.
func meetingMaterial(m MeetingDoc, transcriptChars int) string {
	var b strings.Builder
	fmt.Fprintf(&b, "%s\n", fill(prompts.Output.Meeting, map[string]string{"title": m.Title, "date": m.Date}))
	writeNotes(&b, m)
	if len(m.Transcript) > 0 {
		b.WriteString("\nTranscript:\n")
		used := 0
		for _, l := range m.Transcript {
			line := fmt.Sprintf("%s %s: %s\n", clock(l.T), l.Speaker, strings.TrimSpace(l.Text))
			if used+len(line) > transcriptChars {
				b.WriteString("[transcript shortened]\n")
				break
			}
			used += len(line)
			b.WriteString(line)
		}
	}
	return b.String()
}

// subjectMaterial is a subject's meetings, oldest first, as notes; when they
// don't fit, the oldest go first.
func subjectMaterial(s *Subject, meetings []MeetingDoc, limit int) string {
	blocks := make([]string, len(meetings))
	for i, m := range meetings {
		var b strings.Builder
		fmt.Fprintf(&b, "## %s (%s)\n", m.Title, m.Date)
		writeNotes(&b, m)
		blocks[i] = b.String()
	}
	// Keep the newest that fit.
	used, from := 0, len(blocks)
	for from > 0 && used+len(blocks[from-1]) <= limit {
		from--
		used += len(blocks[from])
	}
	var b strings.Builder
	if s != nil {
		b.WriteString(fill(prompts.Output.Subject, map[string]string{"kind": s.Kind, "name": s.Name}))
		b.WriteString("\n\n")
	}
	if from > 0 {
		fmt.Fprintf(&b, "(%d older meetings left out)\n\n", from)
	}
	b.WriteString(strings.Join(blocks[from:], "\n"))
	return b.String()
}

func writeNotes(b *strings.Builder, m MeetingDoc) {
	if len(m.Attendees) > 0 {
		fmt.Fprintf(b, "Attendees: %s\n", strings.Join(m.Attendees, ", "))
	}
	if m.Overview != "" {
		fmt.Fprintf(b, "Overview: %s\n", m.Overview)
	}
	for _, s := range m.Sections {
		fmt.Fprintf(b, "%s:\n", s.Title)
		for _, p := range s.Bullets {
			fmt.Fprintf(b, "- %s\n", p)
		}
	}
	if len(m.KeyFacts) > 0 {
		b.WriteString("Key facts:\n")
		for _, f := range m.KeyFacts {
			fmt.Fprintf(b, "- %s %s\n", clock(f.T), f.Text)
		}
	}
	if len(m.Decisions) > 0 {
		b.WriteString("Decisions:\n")
		for _, d := range m.Decisions {
			fmt.Fprintf(b, "- %s\n", d)
		}
	}
	if len(m.ActionItems) > 0 {
		b.WriteString("Action items:\n")
		for _, a := range m.ActionItems {
			line := "- " + a.Title
			if a.Owner != "" {
				line += " (" + a.Owner + ")"
			}
			if a.Due != "" {
				line += " due " + a.Due
			}
			b.WriteString(line + "\n")
		}
	}
	if len(m.OpenQuestions) > 0 {
		b.WriteString("Open questions:\n")
		for _, q := range m.OpenQuestions {
			fmt.Fprintf(b, "- %s\n", q)
		}
	}
	if n := strings.TrimSpace(m.UserNotes); n != "" {
		fmt.Fprintf(b, "User's notes:\n%s\n", n)
	}
}
