package capabilities

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/huangyingting/voxbar/server/internal/llm"
)

// Names of the capabilities the API runs.
const (
	CapNotes        = "notes"
	CapOutput       = "output"
	CapSubjectState = "subject_state"
	CapPrepBrief    = "prep_brief"
)

// Feature is the plan feature a request uses (for routing, plans and
// usage): notes are "summary", built-in outputs "output", the user's own
// skills "skill", subject states "subject" and briefs "brief".
func Feature(capability string, input json.RawMessage) (string, error) {
	switch capability {
	case CapNotes:
		return "summary", nil
	case CapOutput:
		var in struct {
			ID string `json:"id"`
		}
		if err := json.Unmarshal(input, &in); err != nil {
			return "", fmt.Errorf("%w: %v", ErrBadInput, err)
		}
		if IsBuiltInOutput(in.ID) {
			return "output", nil
		}
		return "skill", nil
	case CapSubjectState:
		return "subject", nil
	case CapPrepBrief:
		return "brief", nil
	}
	return "", fmt.Errorf("%w: unknown capability %q", ErrBadInput, capability)
}

// Run decodes input and runs capability; the result is JSON-ready.
func Run(ctx context.Context, call Caller, capability string, input json.RawMessage) (any, llm.Usage, error) {
	decode := func(v any) error {
		if err := json.Unmarshal(input, v); err != nil {
			return fmt.Errorf("%w: %v", ErrBadInput, err)
		}
		return nil
	}
	switch capability {
	case CapNotes:
		var in NotesInput
		if err := decode(&in); err != nil {
			return nil, llm.Usage{}, err
		}
		return RunNotes(ctx, call, in)
	case CapOutput:
		var in OutputInput
		if err := decode(&in); err != nil {
			return nil, llm.Usage{}, err
		}
		return RunOutput(ctx, call, in)
	case CapSubjectState:
		var in SubjectStateInput
		if err := decode(&in); err != nil {
			return nil, llm.Usage{}, err
		}
		return RunSubjectState(ctx, call, in)
	case CapPrepBrief:
		var in PrepBriefInput
		if err := decode(&in); err != nil {
			return nil, llm.Usage{}, err
		}
		return RunPrepBrief(ctx, call, in)
	}
	return nil, llm.Usage{}, fmt.Errorf("%w: unknown capability %q", ErrBadInput, capability)
}
