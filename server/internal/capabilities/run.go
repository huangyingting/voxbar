package capabilities

import (
	"context"
	"encoding/json"
	"errors"
	"strconv"
	"strings"

	"github.com/huangyingting/voxbar/server/internal/llm"
)

// Caller sends one chat request to the routed model.
type Caller func(ctx context.Context, req llm.Request) (string, llm.Usage, error)

// ErrBadInput is a request the capability can't run.
var ErrBadInput = errors.New("bad input")

// ErrBadReply is a model reply that stayed unusable after a retry.
var ErrBadReply = errors.New("the model did not return usable JSON")

func addUsage(a *llm.Usage, b llm.Usage) {
	a.InputTokens += b.InputTokens
	a.OutputTokens += b.OutputTokens
}

func messages(system, user string) []llm.Message {
	return []llm.Message{{Role: "system", Content: system}, {Role: "user", Content: user}}
}

// askJSON asks for one JSON object and decodes it, asking once more when
// the reply isn't JSON.
func askJSON(ctx context.Context, call Caller, system, user string, maxTokens int, usage *llm.Usage) (map[string]any, error) {
	req := llm.Request{Messages: messages(system, user), MaxTokens: maxTokens, JSON: true}
	for attempt := 0; attempt < 2; attempt++ {
		text, u, err := call(ctx, req)
		addUsage(usage, u)
		if err != nil {
			return nil, err
		}
		if obj := extractJSON(text); obj != nil {
			return obj, nil
		}
		req.Messages = append(req.Messages,
			llm.Message{Role: "assistant", Content: text},
			llm.Message{Role: "user", Content: "That was not a valid JSON object. Reply with the JSON object only."},
		)
	}
	return nil, ErrBadReply
}

// extractJSON finds the JSON object in a reply (bare, in a code fence, or
// between other text).
func extractJSON(text string) map[string]any {
	text = strings.TrimSpace(text)
	var obj map[string]any
	if json.Unmarshal([]byte(text), &obj) == nil {
		return obj
	}
	start := strings.Index(text, "{")
	end := strings.LastIndex(text, "}")
	if start < 0 || end <= start {
		return nil
	}
	if json.Unmarshal([]byte(text[start:end+1]), &obj) == nil {
		return obj
	}
	return nil
}

// ---- loose JSON readers: models drift from the requested shape ----

func str(v any) string {
	switch t := v.(type) {
	case string:
		return strings.TrimSpace(t)
	case float64:
		return strconv.FormatFloat(t, 'f', -1, 64)
	}
	return ""
}

// strs reads a list of strings, or of objects with a text-like field.
func strs(v any) []string {
	list, _ := v.([]any)
	out := []string{}
	for _, item := range list {
		switch t := item.(type) {
		case string:
			if s := strings.TrimSpace(t); s != "" {
				out = append(out, s)
			}
		case map[string]any:
			for _, key := range []string{"text", "title", "question", "decision"} {
				if s := str(t[key]); s != "" {
					out = append(out, s)
					break
				}
			}
		}
	}
	return out
}

func num(v any) float64 {
	switch t := v.(type) {
	case float64:
		if t < 0 {
			return 0
		}
		return t
	case string:
		return parseClock(t)
	}
	return 0
}

// parseClock reads "mm:ss", "h:mm:ss" or "[mm:ss]" as seconds.
func parseClock(s string) float64 {
	s = strings.Trim(strings.TrimSpace(s), "[]")
	total := 0.0
	for _, part := range strings.Split(s, ":") {
		n := 0.0
		for _, r := range part {
			if r < '0' || r > '9' {
				return 0
			}
			n = n*10 + float64(r-'0')
		}
		total = total*60 + n
	}
	return total
}
