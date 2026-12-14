package capabilities

import (
	"context"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/huangyingting/voxbar/server/internal/llm"
)

// liveCaller calls a real Azure deployment with Entra ID (`az login`):
// VOXBAR_AZURE_LIVE=1 AZURE_OPENAI_BASE_URL=https://<resource>.openai.azure.com/openai/v1
// AZURE_OPENAI_MODEL=<deployment>.
func liveCaller(t *testing.T) Caller {
	t.Helper()
	if os.Getenv("VOXBAR_AZURE_LIVE") != "1" {
		t.Skip("set VOXBAR_AZURE_LIVE=1 to call Azure")
	}
	cred, err := llm.NewEntraToken("")
	if err != nil {
		t.Fatal(err)
	}
	p, err := llm.NewWithOptions("azure", llm.Options{
		BaseURL: os.Getenv("AZURE_OPENAI_BASE_URL"), Credential: cred, ReasoningEffort: "low",
	})
	if err != nil {
		t.Fatal(err)
	}
	model := os.Getenv("AZURE_OPENAI_MODEL")
	return func(ctx context.Context, req llm.Request) (string, llm.Usage, error) {
		req.Model = model
		return p.Complete(ctx, req)
	}
}

var salesCall = []Line{
	{T: 4, Speaker: "Maya (VoxBar)", Text: "Thanks for joining. Last time you said the sales team loses notes from customer visits."},
	{T: 15, Speaker: "Tom (ACME)", Text: "Right. Forty reps, mostly in the field, and the CRM is always out of date."},
	{T: 31, Speaker: "Tom (ACME)", Text: "Our budget for this is around twelve thousand dollars a year, and we need it live before the April sales kickoff."},
	{T: 52, Speaker: "Maya (VoxBar)", Text: "Who else is involved in the decision?"},
	{T: 58, Speaker: "Tom (ACME)", Text: "Linda, our CFO, signs off. We are also looking at Otter."},
	{T: 75, Speaker: "Maya (VoxBar)", Text: "Then let's do a two-week pilot with ten reps starting March 3. I'll send the pilot agreement by Friday."},
	{T: 92, Speaker: "Tom (ACME)", Text: "Works for me. I'll get Linda on the next call."},
}

func TestLiveSalesCall(t *testing.T) {
	call := liveCaller(t)
	ctx, cancel := context.WithTimeout(t.Context(), 4*time.Minute)
	defer cancel()

	var outputs []OutputRef
	for _, o := range Outputs() {
		if o.Scope == "meeting" {
			outputs = append(outputs, OutputRef{ID: o.ID, Name: o.Name, Description: o.Description})
		}
	}
	notes, usage, err := RunNotes(ctx, call, NotesInput{
		Title: "ACME follow-up", Date: "2026-12-14", Language: "auto", Length: "balanced",
		Transcript: salesCall, UserNotes: "budget\ndecision maker", Outputs: outputs,
		Subjects: []Subject{{Name: "ACME", Kind: "customer"}},
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("notes: %+v\nusage: %+v", notes, usage)
	if notes.Overview == "" || len(notes.Sections) == 0 || len(notes.ActionItems) == 0 {
		t.Error("notes should have an overview, sections and action items")
	}
	if !factMentions(notes.KeyFacts, "12") || !factMentions(notes.KeyFacts, "March") {
		t.Errorf("key facts should hold the budget and the pilot date: %+v", notes.KeyFacts)
	}
	if notes.Subject == nil || notes.Subject.Name != "ACME" || notes.Subject.Kind != "customer" {
		t.Errorf("subject: %+v", notes.Subject)
	}
	suggested := map[string]bool{}
	for _, s := range notes.SuggestedOutputs {
		suggested[s.ID] = true
	}
	if !suggested["out_crm_update"] && !suggested["skill_followup_email"] {
		t.Errorf("a sales call should suggest a CRM update or a follow-up email: %+v", notes.SuggestedOutputs)
	}

	crm, _, err := RunOutput(ctx, call, OutputInput{ID: "out_crm_update", Language: "auto", Meetings: []MeetingDoc{{
		Title: "ACME follow-up", Date: "2026-12-14", Overview: notes.Overview, Transcript: salesCall,
	}}})
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("crm:\n%s", crm.Text)
	for _, want := range []string{"Budget", "Otter", "Linda"} {
		if !strings.Contains(crm.Text, want) {
			t.Errorf("CRM update missing %q", want)
		}
	}

	state, _, err := RunSubjectState(ctx, call, SubjectStateInput{
		Subject: Subject{Name: "ACME", Kind: "customer"}, Language: "auto",
		Meetings: []MeetingDoc{{Title: "ACME follow-up", Date: "2026-12-14", Overview: notes.Overview,
			Decisions: notes.Decisions, ActionItems: notes.ActionItems, KeyFacts: notes.KeyFacts}},
	})
	if err != nil || state.State == "" {
		t.Fatalf("state %+v %v", state, err)
	}
	t.Logf("state: %+v", state)

	brief, _, err := RunPrepBrief(ctx, call, PrepBriefInput{
		Title: "ACME pilot review", StartsAt: "2026-12-18 10:00", Attendees: []string{"Tom", "Linda"},
		Language: "auto", Subject: &Subject{Name: "ACME", Kind: "customer"}, State: state.State,
		OpenItems: []string{"Send the pilot agreement (Maya, due Friday)"},
	})
	if err != nil || brief.Text == "" {
		t.Fatalf("brief %+v %v", brief, err)
	}
	t.Logf("brief:\n%s", brief.Text)
}

func TestLiveChineseClass(t *testing.T) {
	call := liveCaller(t)
	ctx, cancel := context.WithTimeout(t.Context(), 4*time.Minute)
	defer cancel()
	class := []Line{
		{T: 3, Speaker: "老师", Text: "同学们好，这节课我们讲导数的定义。"},
		{T: 20, Speaker: "老师", Text: "导数就是函数在某一点的瞬时变化率，定义是极限 f(x+h)-f(x) 除以 h，h 趋近于零。"},
		{T: 48, Speaker: "老师", Text: "比如 f(x) 等于 x 的平方，它的导数是 2x。"},
		{T: 70, Speaker: "老师", Text: "作业是课本第三章习题一到十，下周三交。期中考试会考导数的定义。"},
	}
	notes, _, err := RunNotes(ctx, call, NotesInput{
		Title: "微积分 第三讲", Date: "2026-12-14", Language: "zh-CN", Transcript: class,
		Outputs: []OutputRef{
			{ID: "out_study_notes", Name: "Study notes", Description: "Concepts, definitions and what to review."},
			{ID: "out_flashcards", Name: "Flashcards", Description: "Question and answer cards for revision."},
			{ID: "out_crm_update", Name: "CRM update", Description: "Deal fields to paste into your CRM."},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("notes: %+v", notes)
	if notes.Subject == nil || notes.Subject.Kind != "course" {
		t.Errorf("a class belongs to a course: %+v", notes.Subject)
	}
	for _, s := range notes.SuggestedOutputs {
		if s.ID == "out_crm_update" {
			t.Error("a class should not suggest a CRM update")
		}
	}
	if len(notes.ActionItems) == 0 {
		t.Error("homework is an action item")
	}
	cards, _, err := RunOutput(ctx, call, OutputInput{ID: "out_flashcards", Language: "zh-CN",
		Meetings: []MeetingDoc{{Title: "微积分 第三讲", Date: "2026-12-14", Transcript: class}}})
	if err != nil || !strings.Contains(cards.Text, "Q:") || !strings.Contains(cards.Text, "A:") {
		t.Fatalf("flashcards %q %v", cards.Text, err)
	}
	t.Logf("cards:\n%s", cards.Text)
}

func factMentions(facts []KeyFact, s string) bool {
	for _, f := range facts {
		if strings.Contains(f.Text, s) {
			return true
		}
	}
	return false
}
