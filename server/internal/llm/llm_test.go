package llm

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestAnthropicMovesSystemPromptsAndStreams(t *testing.T) {
	var got anthropicRequest
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/messages" || r.Header.Get("x-api-key") != "key" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		_ = json.NewDecoder(r.Body).Decode(&got)
		if !got.Stream {
			fmt.Fprint(w, `{"content":[{"type":"text","text":"Hi there"}],"usage":{"input_tokens":12,"output_tokens":3}}`)
			return
		}
		for _, e := range []string{
			`{"type":"message_start","message":{"usage":{"input_tokens":12}}}`,
			`{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}`,
			`{"type":"content_block_delta","delta":{"type":"text_delta","text":" there"}}`,
			`{"type":"message_delta","usage":{"output_tokens":3}}`,
		} {
			fmt.Fprintf(w, "event: x\ndata: %s\n\n", e)
		}
	}))
	defer srv.Close()
	p, _ := New("anthropic", srv.URL, "key", nil)
	req := Request{Model: "claude", Messages: []Message{
		{Role: "system", Content: "Be brief."},
		{Role: "user", Content: "Hello"},
	}, Temperature: new(0.2)}

	text, usage, err := p.Complete(t.Context(), req)
	if err != nil || text != "Hi there" || usage.InputTokens != 12 || usage.OutputTokens != 3 {
		t.Fatalf("complete: %q %+v %v", text, usage, err)
	}
	if got.System != "Be brief." || len(got.Messages) != 1 || got.MaxTokens != anthropicMinTokens {
		t.Fatalf("request: %+v", got)
	}

	var parts []string
	usage, err = p.Stream(t.Context(), req, func(d string) error {
		parts = append(parts, d)
		return nil
	})
	if err != nil || strings.Join(parts, "") != "Hi there" || usage.OutputTokens != 3 {
		t.Fatalf("stream: %v %+v %v", parts, usage, err)
	}
}

func TestUpstreamErrorsDoNotLeakBodies(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusTooManyRequests)
		fmt.Fprint(w, `{"error":"secret prompt echoed here"}`)
	}))
	defer srv.Close()
	p, _ := New("openai", srv.URL, "key", nil)
	_, _, err := p.Complete(t.Context(), Request{Model: "m", Messages: []Message{{Role: "user", Content: "x"}}})
	if err == nil || strings.Contains(err.Error(), "secret") || !strings.Contains(err.Error(), "429") {
		t.Fatalf("error: %v", err)
	}
}

func TestAnthropicRefusalIsAnError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req anthropicRequest
		_ = json.NewDecoder(r.Body).Decode(&req)
		if !req.Stream {
			fmt.Fprint(w, `{"stop_reason":"refusal","content":[],"usage":{"input_tokens":5,"output_tokens":0}}`)
			return
		}
		fmt.Fprint(w, "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"refusal\"},\"usage\":{\"output_tokens\":0}}\n\n")
	}))
	defer srv.Close()
	p, _ := New("anthropic", srv.URL, "key", nil)
	req := Request{Model: "claude", Messages: []Message{{Role: "user", Content: "x"}}}
	if _, _, err := p.Complete(t.Context(), req); !errors.Is(err, ErrDeclined) {
		t.Fatalf("complete: %v", err)
	}
	if _, err := p.Stream(t.Context(), req, func(string) error { return nil }); !errors.Is(err, ErrDeclined) {
		t.Fatalf("stream: %v", err)
	}
}
