package llm

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"
)

type staticToken string

func (s staticToken) Token(context.Context) (string, error) { return string(s), nil }

func TestAzureSignsWithEntraAndSendsCompletionTokens(t *testing.T) {
	var got map[string]any
	var auth, key string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		auth, key = r.Header.Get("Authorization"), r.Header.Get("api-key")
		_ = json.NewDecoder(r.Body).Decode(&got)
		fmt.Fprint(w, `{"choices":[{"message":{"role":"assistant","content":"{\"ok\":true}"}}],"usage":{"prompt_tokens":5,"completion_tokens":2}}`)
	}))
	defer srv.Close()

	p, err := NewWithOptions("azure", Options{BaseURL: srv.URL, Credential: staticToken("entra-token"), ReasoningEffort: "low"})
	if err != nil {
		t.Fatal(err)
	}
	text, usage, err := p.Complete(t.Context(), Request{
		Model: "gpt-6-luna", Messages: []Message{{Role: "user", Content: "Hi"}},
		MaxTokens: 1000, Temperature: new(0.2), JSON: true,
	})
	if err != nil || text != `{"ok":true}` || usage.InputTokens != 5 {
		t.Fatalf("complete: %q %+v %v", text, usage, err)
	}
	if auth != "Bearer entra-token" || key != "" {
		t.Errorf("auth %q key %q", auth, key)
	}
	if got["max_completion_tokens"] != float64(1000) || got["max_tokens"] != nil {
		t.Errorf("token limit field: %v", got)
	}
	if got["temperature"] != nil {
		t.Error("temperature is not sent to Azure reasoning models")
	}
	if got["reasoning_effort"] != "low" || got["response_format"] == nil {
		t.Errorf("effort/json: %v", got)
	}

	// An API key goes in the api-key header.
	p, _ = NewWithOptions("azure", Options{BaseURL: srv.URL, APIKey: "k"})
	if _, _, err := p.Complete(t.Context(), Request{Model: "m", Messages: []Message{{Role: "user", Content: "Hi"}}}); err != nil {
		t.Fatal(err)
	}
	if key != "k" || auth != "" {
		t.Errorf("auth %q key %q", auth, key)
	}

	if _, err := NewWithOptions("azure", Options{BaseURL: srv.URL}); err == nil {
		t.Error("azure needs a key or a credential")
	}
}

// TestAzureLive calls a real Azure deployment with Entra ID (`az login`):
// VOXBAR_AZURE_LIVE=1 AZURE_OPENAI_BASE_URL=https://<resource>.openai.azure.com/openai/v1
// AZURE_OPENAI_MODEL=<deployment>.
func TestAzureLive(t *testing.T) {
	if os.Getenv("VOXBAR_AZURE_LIVE") != "1" {
		t.Skip("set VOXBAR_AZURE_LIVE=1 to call Azure")
	}
	cred, err := NewEntraToken("")
	if err != nil {
		t.Fatal(err)
	}
	p, err := NewWithOptions("azure", Options{BaseURL: os.Getenv("AZURE_OPENAI_BASE_URL"), Credential: cred, ReasoningEffort: "low"})
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 2*time.Minute)
	defer cancel()
	req := Request{Model: os.Getenv("AZURE_OPENAI_MODEL"), MaxTokens: 400, JSON: true,
		Messages: []Message{{Role: "user", Content: `Reply with the JSON object {"answer": "OK"}.`}}}
	text, usage, err := p.Complete(ctx, req)
	if err != nil || !strings.Contains(text, "OK") || usage.OutputTokens == 0 {
		t.Fatalf("complete: %q %+v %v", text, usage, err)
	}
	var streamed strings.Builder
	req.JSON = false
	req.Messages = []Message{{Role: "user", Content: "Count from 1 to 3, digits only."}}
	if _, err := p.Stream(ctx, req, func(d string) error { streamed.WriteString(d); return nil }); err != nil ||
		!strings.Contains(streamed.String(), "3") {
		t.Fatalf("stream: %q %v", streamed.String(), err)
	}
}
