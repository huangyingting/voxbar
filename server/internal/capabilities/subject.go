package capabilities

import (
	"context"
	"fmt"
	"strings"

	"github.com/huangyingting/voxbar/server/internal/llm"
)

// SubjectStateInput updates where things stand for a subject.
type SubjectStateInput struct {
	Subject  Subject      `json:"subject"`
	Language string       `json:"language"`
	Previous string       `json:"previous"` // the last state, if any
	Meetings []MeetingDoc `json:"meetings"` // oldest first
}

// SubjectState is a subject's current picture.
type SubjectState struct {
	State      string   `json:"state"`
	Highlights []string `json:"highlights"`
}

// SubjectStatePrompt is the request for a subject's state.
func SubjectStatePrompt(in SubjectStateInput) (system, user string, err error) {
	if strings.TrimSpace(in.Subject.Name) == "" || len(in.Meetings) == 0 {
		return "", "", fmt.Errorf("%w: a subject and its meetings are needed", ErrBadInput)
	}
	kind := in.Subject.Kind
	if !validKind(kind) {
		kind = "project"
	}
	p := prompts.SubjectState
	values := map[string]string{"kind": kind, "name": in.Subject.Name}
	parts := []string{fill(p.User, values)}
	if prev := strings.TrimSpace(in.Previous); prev != "" {
		parts = append(parts, p.Previous+"\n"+prev)
	}
	parts = append(parts, p.Meetings+"\n"+subjectMaterial(nil, in.Meetings, subjectMaterialChars), p.Shape)
	return fill(p.System, values) + " " + languageDirective(in.Language), strings.Join(parts, "\n\n"), nil
}

// RunSubjectState writes the subject's current state.
func RunSubjectState(ctx context.Context, call Caller, in SubjectStateInput) (SubjectState, llm.Usage, error) {
	var usage llm.Usage
	system, user, err := SubjectStatePrompt(in)
	if err != nil {
		return SubjectState{}, usage, err
	}
	obj, err := askJSON(ctx, call, system, user, 4_000, &usage)
	if err != nil {
		return SubjectState{}, usage, err
	}
	state := SubjectState{State: str(obj["state"]), Highlights: strs(obj["highlights"])}
	if len(state.Highlights) > 5 {
		state.Highlights = state.Highlights[:5]
	}
	if state.State == "" {
		return SubjectState{}, usage, ErrBadReply
	}
	return state, usage, nil
}

// PrepBriefInput is an upcoming meeting and what came before it.
type PrepBriefInput struct {
	Title     string       `json:"title"`
	StartsAt  string       `json:"starts_at"`
	Attendees []string     `json:"attendees"`
	Language  string       `json:"language"`
	Subject   *Subject     `json:"subject"`
	State     string       `json:"state"`    // the subject's state, if any
	Meetings  []MeetingDoc `json:"meetings"` // earlier related meetings, oldest first
	OpenItems []string     `json:"open_items"`
}

// PrepBriefPrompt is the request for a pre-meeting brief.
func PrepBriefPrompt(in PrepBriefInput) (system, user string, err error) {
	if strings.TrimSpace(in.Title) == "" {
		return "", "", fmt.Errorf("%w: the meeting needs a title", ErrBadInput)
	}
	p := prompts.PrepBrief
	attendees := strings.Join(in.Attendees, ", ")
	if attendees == "" {
		attendees = "the attendees"
	}
	parts := []string{fill(p.User, map[string]string{"title": in.Title, "time": in.StartsAt, "attendees": attendees})}
	if in.Subject != nil && in.Subject.Name != "" {
		parts = append(parts, fmt.Sprintf("It is about %s \"%s\".", in.Subject.Kind, in.Subject.Name))
	}
	if s := strings.TrimSpace(in.State); s != "" {
		parts = append(parts, "Where things stand:\n"+s)
	}
	if len(in.OpenItems) > 0 {
		parts = append(parts, "Open items:\n- "+strings.Join(in.OpenItems, "\n- "))
	}
	if len(in.Meetings) > 0 {
		parts = append(parts, "Earlier meetings:\n"+subjectMaterial(nil, in.Meetings, subjectMaterialChars/2))
	} else if strings.TrimSpace(in.State) == "" {
		parts = append(parts, p.None)
	}
	return p.System + " " + languageDirective(in.Language), strings.Join(parts, "\n\n"), nil
}

// RunPrepBrief writes a brief for an upcoming meeting.
func RunPrepBrief(ctx context.Context, call Caller, in PrepBriefInput) (OutputResult, llm.Usage, error) {
	var usage llm.Usage
	system, user, err := PrepBriefPrompt(in)
	if err != nil {
		return OutputResult{}, usage, err
	}
	text, u, err := call(ctx, llm.Request{Messages: messages(system, user), MaxTokens: 6_000})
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
