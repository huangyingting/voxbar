package capabilities

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"sync"
	"testing"

	"github.com/huangyingting/voxbar/server/internal/llm"
)

// fakeModel records requests and answers with reply(request).
type fakeModel struct {
	mu       sync.Mutex
	requests []llm.Request
	reply    func(req llm.Request) string
}

func (f *fakeModel) call(_ context.Context, req llm.Request) (string, llm.Usage, error) {
	f.mu.Lock()
	f.requests = append(f.requests, req)
	f.mu.Unlock()
	return f.reply(req), llm.Usage{InputTokens: 100, OutputTokens: 10}, nil
}

func userText(req llm.Request) string { return req.Messages[len(req.Messages)-1].Content }

func systemText(req llm.Request) string { return req.Messages[0].Content }

const notesReply = `Here you go:
{"overview": "ACME will pilot VoxBar in March.",
 "sections": [{"title": "Pilot scope", "bullets": ["20 seats", "Sales team only"]}, {"title": "Empty", "bullets": []}],
 "key_facts": [{"text": "Budget 12k USD", "t": "05:30"}, {"text": "Kickoff March 3", "t": 610}],
 "decisions": ["Run a pilot"],
 "action_items": [{"title": "Send the contract", "owner": "Maya", "due": "2026-12-18"}, {"title": "Book kickoff", "owner": "", "due": "next week"}],
 "open_questions": [{"question": "Who signs?"}],
 "topics": ["Pilot", "Budget"],
 "suggested_outputs": [{"id": "out_crm_update", "reason": "A deal moved forward"}, {"id": "not_offered", "reason": "x"}, {"id": "skill_followup_email", "reason": "Recap for ACME"}],
 "subject": {"name": "acme corp", "kind": "Customer"}}`

func notesInput() NotesInput {
	return NotesInput{
		Title:    "ACME pilot call",
		Date:     "2026-12-14",
		Language: "auto",
		Transcript: []Line{
			{T: 330, Speaker: "Maya", Text: "Our budget is twelve thousand dollars."},
			{T: 610, Speaker: "Leo", Text: "We can kick off on March 3."},
		},
		UserNotes: "budget?\nkickoff date",
		Outputs: []OutputRef{
			{ID: "out_crm_update", Name: "CRM update", Description: "Deal fields"},
			{ID: "skill_followup_email", Name: "Follow-up email", Description: "Recap email"},
		},
		Subjects: []Subject{{Name: "ACME Corp", Kind: "customer"}},
	}
}

func TestNotesAreAdaptiveAndChecked(t *testing.T) {
	model := &fakeModel{reply: func(llm.Request) string { return notesReply }}
	notes, usage, err := RunNotes(context.Background(), model.call, notesInput())
	if err != nil {
		t.Fatal(err)
	}
	req := model.requests[0]
	user := userText(req)
	for _, want := range []string{
		prompts.Notes.Adaptive,                                 // no pinned format
		"[05:30] Maya: Our budget is twelve thousand dollars.", // the transcript
		"budget?\nkickoff date",                                // the user's notes
		"- out_crm_update: CRM update (Deal fields)",           // outputs to suggest from
		"- ACME Corp (customer)",                               // existing subjects
		`"key_facts"`,                                          // the JSON shape
	} {
		if !strings.Contains(user, want) {
			t.Errorf("prompt is missing %q", want)
		}
	}
	if !req.JSON {
		t.Error("notes should ask for JSON")
	}
	if !strings.Contains(systemText(req), "language of the conversation") {
		t.Error("auto language directive missing")
	}

	if notes.Overview != "ACME will pilot VoxBar in March." {
		t.Errorf("overview %q", notes.Overview)
	}
	if len(notes.Sections) != 1 || notes.Sections[0].Title != "Pilot scope" {
		t.Errorf("empty sections should be dropped: %+v", notes.Sections)
	}
	if len(notes.KeyFacts) != 2 || notes.KeyFacts[0].T != 330 || notes.KeyFacts[1].T != 610 {
		t.Errorf("key facts %+v", notes.KeyFacts)
	}
	if notes.ActionItems[0].Due != "2026-12-18" || notes.ActionItems[1].Due != "" {
		t.Errorf("due dates must be ISO or empty: %+v", notes.ActionItems)
	}
	if len(notes.OpenQuestions) != 1 || notes.OpenQuestions[0] != "Who signs?" {
		t.Errorf("questions %+v", notes.OpenQuestions)
	}
	if len(notes.SuggestedOutputs) != 2 || notes.SuggestedOutputs[1].ID != "skill_followup_email" {
		t.Errorf("only offered outputs may be suggested: %+v", notes.SuggestedOutputs)
	}
	if notes.Subject == nil || notes.Subject.Name != "ACME Corp" || notes.Subject.Kind != "customer" {
		t.Errorf("subject should match the existing one: %+v", notes.Subject)
	}
	if usage.InputTokens != 100 {
		t.Errorf("usage %+v", usage)
	}
}

func TestNotesFollowAPinnedFormat(t *testing.T) {
	model := &fakeModel{reply: func(llm.Request) string { return `{"overview": "x", "subject": {"name": "Q", "kind": "weird"}}` }}
	in := notesInput()
	in.Format = &Format{Name: "Sales call", Sections: []string{"Pain points", "Next steps"}, Guidance: "Use BANT."}
	in.Language = "zh-CN"
	notes, _, err := RunNotes(context.Background(), model.call, in)
	if err != nil {
		t.Fatal(err)
	}
	user := userText(model.requests[0])
	if !strings.Contains(user, "Sections, in this order: Pain points, Next steps") ||
		!strings.Contains(user, "Use BANT.") || strings.Contains(user, prompts.Notes.Adaptive) {
		t.Errorf("pinned format not used:\n%s", user)
	}
	if !strings.Contains(systemText(model.requests[0]), "简体中文") {
		t.Error("Chinese directive missing")
	}
	if notes.Subject != nil {
		t.Error("an unknown subject kind is dropped")
	}
	if notes.Sections == nil || notes.KeyFacts == nil || notes.SuggestedOutputs == nil {
		t.Error("missing lists must be empty, not null")
	}
}

func TestNotesRetryOnceWhenTheReplyIsNotJSON(t *testing.T) {
	n := 0
	model := &fakeModel{reply: func(llm.Request) string {
		n++
		if n == 1 {
			return "Sorry, here are the notes in prose."
		}
		return `{"overview": "Fixed"}`
	}}
	notes, _, err := RunNotes(context.Background(), model.call, notesInput())
	if err != nil || notes.Overview != "Fixed" {
		t.Fatalf("notes %+v err %v", notes, err)
	}
	if len(model.requests[1].Messages) != 4 {
		t.Error("the retry should carry the bad reply and a correction")
	}

	always := &fakeModel{reply: func(llm.Request) string { return "never json" }}
	if _, _, err := RunNotes(context.Background(), always.call, notesInput()); !errors.Is(err, ErrBadReply) {
		t.Errorf("want ErrBadReply, got %v", err)
	}
}

func TestLongMeetingsAreCondensedPartByPart(t *testing.T) {
	model := &fakeModel{reply: func(req llm.Request) string {
		if req.JSON {
			return `{"overview": "Long"}`
		}
		return "- condensed"
	}}
	in := notesInput()
	in.Transcript = nil
	for i := 0; i < 3000; i++ {
		in.Transcript = append(in.Transcript, Line{T: float64(i * 5), Speaker: "A", Text: strings.Repeat("point ", 10)})
	}
	if _, _, err := RunNotes(context.Background(), model.call, in); err != nil {
		t.Fatal(err)
	}
	condenseCalls := 0
	var final llm.Request
	for _, r := range model.requests {
		if r.JSON {
			final = r
		} else {
			condenseCalls++
		}
	}
	if condenseCalls < 3 {
		t.Errorf("expected several condense calls, got %d", condenseCalls)
	}
	if !strings.Contains(userText(final), prompts.Notes.Condensed) || !strings.Contains(userText(final), "Part 3:") {
		t.Error("the notes should be written from the condensed parts, in order")
	}
}

func TestNothingToWriteNotesFrom(t *testing.T) {
	model := &fakeModel{reply: func(llm.Request) string { return "{}" }}
	if _, _, err := RunNotes(context.Background(), model.call, NotesInput{Title: "x"}); !errors.Is(err, ErrBadInput) {
		t.Errorf("want ErrBadInput, got %v", err)
	}
}

func TestOutputsUseTheServersPrompts(t *testing.T) {
	model := &fakeModel{reply: func(llm.Request) string { return "```markdown\n**Account:** ACME\n```" }}
	meeting := MeetingDoc{Title: "ACME call", Date: "2026-12-14", Overview: "Pilot agreed",
		Transcript: []Line{{T: 5, Speaker: "Maya", Text: "Budget is 12k."}}}
	res, _, err := RunOutput(context.Background(), model.call, OutputInput{
		ID: "out_crm_update", Instructions: "ignored for built-ins", Meetings: []MeetingDoc{meeting},
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Text != "**Account:** ACME" {
		t.Errorf("fence should be stripped: %q", res.Text)
	}
	spec, _ := Output("out_crm_update")
	user := userText(model.requests[0])
	if !strings.Contains(user, spec.Prompt) || strings.Contains(user, "ignored for built-ins") {
		t.Error("a built-in output uses the server's prompt")
	}
	if !strings.Contains(user, "[00:05] Maya: Budget is 12k.") || !strings.Contains(user, "Overview: Pilot agreed") {
		t.Errorf("a single meeting goes with notes and transcript:\n%s", user)
	}

	// The user's own skill.
	if _, _, err := RunOutput(context.Background(), model.call, OutputInput{
		ID: "my_skill", Instructions: "Write a haiku.", Meetings: []MeetingDoc{meeting},
	}); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(userText(model.requests[1]), "Instructions: Write a haiku.") {
		t.Error("custom instructions missing")
	}
	if _, _, err := RunOutput(context.Background(), model.call, OutputInput{ID: "nope", Meetings: []MeetingDoc{meeting}}); !errors.Is(err, ErrBadInput) {
		t.Errorf("unknown output without instructions: %v", err)
	}
}

func TestSubjectOutputsKeepTheNewestMeetings(t *testing.T) {
	var meetings []MeetingDoc
	for i := 0; i < 400; i++ {
		meetings = append(meetings, MeetingDoc{
			Title: "Class " + strings.Repeat("x", 3), Date: "2026-12-01",
			Overview: strings.Repeat("Lecture content. ", 30),
		})
	}
	meetings[len(meetings)-1].Title = "Final class"
	model := &fakeModel{reply: func(llm.Request) string { return "Review" }}
	if _, _, err := RunOutput(context.Background(), model.call, OutputInput{
		ID: "subj_exam_review", Subject: &Subject{Name: "Calculus", Kind: "course"}, Meetings: meetings,
	}); err != nil {
		t.Fatal(err)
	}
	user := userText(model.requests[0])
	if !strings.Contains(user, `course "Calculus"`) || !strings.Contains(user, "## Final class") ||
		!strings.Contains(user, "older meetings left out") {
		t.Error("subject material should name the subject and keep the newest meetings")
	}
	if strings.Contains(user, "Transcript:") {
		t.Error("subject outputs read notes, not transcripts")
	}
}

func TestSubjectStateAndBrief(t *testing.T) {
	model := &fakeModel{reply: func(req llm.Request) string {
		if req.JSON {
			return `{"state": "Pilot signed; kickoff March 3.", "highlights": ["12k budget", "a", "b", "c", "d", "e"]}`
		}
		return "## Brief"
	}}
	state, _, err := RunSubjectState(context.Background(), model.call, SubjectStateInput{
		Subject: Subject{Name: "ACME", Kind: "customer"}, Previous: "Evaluating.",
		Meetings: []MeetingDoc{{Title: "Call", Date: "2026-12-14", Overview: "Signed."}},
	})
	if err != nil || state.State == "" || len(state.Highlights) != 5 {
		t.Fatalf("state %+v err %v", state, err)
	}
	if !strings.Contains(userText(model.requests[0]), "Evaluating.") {
		t.Error("the previous state is passed on")
	}
	brief, _, err := RunPrepBrief(context.Background(), model.call, PrepBriefInput{
		Title: "ACME weekly", StartsAt: "2026-12-15 10:00", Attendees: []string{"Maya"},
		Subject: &Subject{Name: "ACME", Kind: "customer"}, State: state.State, OpenItems: []string{"Send contract (Maya)"},
	})
	if err != nil || brief.Text != "## Brief" {
		t.Fatalf("brief %+v err %v", brief, err)
	}
	user := userText(model.requests[1])
	for _, want := range []string{"ACME weekly", "Maya", "Pilot signed", "Send contract"} {
		if !strings.Contains(user, want) {
			t.Errorf("brief prompt missing %q", want)
		}
	}
}

func TestFeatures(t *testing.T) {
	cases := map[string]string{
		`notes|{}`:                       "summary",
		`output|{"id":"out_flashcards"}`: "output",
		`output|{"id":"my_custom"}`:      "skill",
		`subject_state|{}`:               "subject",
		`prep_brief|{}`:                  "brief",
	}
	for in, want := range cases {
		capName, input, _ := strings.Cut(in, "|")
		got, err := Feature(capName, json.RawMessage(input))
		if err != nil || got != want {
			t.Errorf("%s: got %q %v, want %q", in, got, err, want)
		}
	}
	if _, err := Feature("teleport", nil); !errors.Is(err, ErrBadInput) {
		t.Error("unknown capability")
	}
}

func TestPromptsFileIsComplete(t *testing.T) {
	ids := map[string]bool{}
	for _, o := range prompts.Outputs {
		if o.ID == "" || o.Name == "" || o.Prompt == "" || (o.Scope != "meeting" && o.Scope != "subject") {
			t.Errorf("incomplete output %+v", o)
		}
		if ids[o.ID] {
			t.Errorf("duplicate output %s", o.ID)
		}
		ids[o.ID] = true
		for _, k := range o.Kinds {
			if !validKind(k) && k != "general" {
				t.Errorf("%s: unknown kind %s", o.ID, k)
			}
		}
	}
	if prompts.Notes.Shape == "" || prompts.SubjectState.Shape == "" || prompts.PrepBrief.User == "" {
		t.Error("missing prompt text")
	}
}
