// Package llm talks to the upstream model APIs: any OpenAI-compatible
// chat completions API, and Anthropic's Messages API.
package llm

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

// Message is one chat message ("system", "user" or "assistant").
type Message struct {
	Role    string `json:"role"`
	Content string `json:"content"`
}

// Request is a chat completion request for one model.
type Request struct {
	Model       string
	Messages    []Message
	MaxTokens   int
	Temperature *float64
}

// Usage is the token count the upstream reported.
type Usage struct {
	InputTokens  int64
	OutputTokens int64
}

// UpstreamError is a failed upstream call (its body is not passed on: it
// can echo the request).
type UpstreamError struct {
	Status int
}

func (e *UpstreamError) Error() string { return fmt.Sprintf("upstream returned %d", e.Status) }

// ErrDeclined is a request the model refused to answer.
var ErrDeclined = errors.New("the model declined the request")

// Provider is an upstream model API.
type Provider interface {
	Complete(ctx context.Context, req Request) (string, Usage, error)
	// Stream calls onDelta with each piece of text as it is generated.
	Stream(ctx context.Context, req Request, onDelta func(string) error) (Usage, error)
}

// New returns the provider for an API type ("openai" or "anthropic").
func New(kind, baseURL, apiKey string, client *http.Client) (Provider, error) {
	if client == nil {
		client = &http.Client{Timeout: 5 * time.Minute}
	}
	switch kind {
	case "openai":
		return &openAI{baseURL: baseURL, apiKey: apiKey, http: client}, nil
	case "anthropic":
		return &anthropic{baseURL: baseURL, apiKey: apiKey, http: client}, nil
	}
	return nil, fmt.Errorf("unknown provider type %q", kind)
}

func post(ctx context.Context, client *http.Client, url string, headers map[string]string, body any) (*http.Response, error) {
	data, err := json.Marshal(body)
	if err != nil {
		return nil, err
	}
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(data))
	if err != nil {
		return nil, err
	}
	httpReq.Header.Set("Content-Type", "application/json")
	for k, v := range headers {
		httpReq.Header.Set(k, v)
	}
	resp, err := client.Do(httpReq)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode/100 != 2 {
		_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 1<<16))
		resp.Body.Close()
		return nil, &UpstreamError{Status: resp.StatusCode}
	}
	return resp, nil
}

// sseData calls onData with the payload of each "data:" line of an SSE
// stream until "[DONE]" or the end of the stream.
func sseData(r io.Reader, onData func([]byte) error) error {
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 64*1024), 4*1024*1024)
	for scanner.Scan() {
		line := scanner.Text()
		data, ok := strings.CutPrefix(line, "data:")
		if !ok {
			continue
		}
		data = strings.TrimSpace(data)
		if data == "[DONE]" {
			return nil
		}
		if data == "" {
			continue
		}
		if err := onData([]byte(data)); err != nil {
			return err
		}
	}
	return scanner.Err()
}

// ---- OpenAI-compatible ----

type openAI struct {
	baseURL string
	apiKey  string
	http    *http.Client
}

type openAIRequest struct {
	Model         string         `json:"model"`
	Messages      []Message      `json:"messages"`
	MaxTokens     int            `json:"max_tokens,omitempty"`
	Temperature   *float64       `json:"temperature,omitempty"`
	Stream        bool           `json:"stream,omitempty"`
	StreamOptions map[string]any `json:"stream_options,omitempty"`
}

type openAIUsage struct {
	PromptTokens     int64 `json:"prompt_tokens"`
	CompletionTokens int64 `json:"completion_tokens"`
}

func (o *openAI) request(req Request, stream bool) openAIRequest {
	r := openAIRequest{
		Model:       req.Model,
		Messages:    req.Messages,
		MaxTokens:   req.MaxTokens,
		Temperature: req.Temperature,
		Stream:      stream,
	}
	if stream {
		r.StreamOptions = map[string]any{"include_usage": true}
	}
	return r
}

func (o *openAI) headers() map[string]string {
	if o.apiKey == "" {
		return nil
	}
	return map[string]string{"Authorization": "Bearer " + o.apiKey}
}

func (o *openAI) Complete(ctx context.Context, req Request) (string, Usage, error) {
	resp, err := post(ctx, o.http, o.baseURL+"/chat/completions", o.headers(), o.request(req, false))
	if err != nil {
		return "", Usage{}, err
	}
	defer resp.Body.Close()
	var out struct {
		Choices []struct {
			Message Message `json:"message"`
		} `json:"choices"`
		Usage openAIUsage `json:"usage"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		return "", Usage{}, err
	}
	if len(out.Choices) == 0 {
		return "", Usage{}, errors.New("upstream returned no choices")
	}
	return out.Choices[0].Message.Content,
		Usage{InputTokens: out.Usage.PromptTokens, OutputTokens: out.Usage.CompletionTokens}, nil
}

func (o *openAI) Stream(ctx context.Context, req Request, onDelta func(string) error) (Usage, error) {
	resp, err := post(ctx, o.http, o.baseURL+"/chat/completions", o.headers(), o.request(req, true))
	if err != nil {
		return Usage{}, err
	}
	defer resp.Body.Close()
	var usage Usage
	err = sseData(resp.Body, func(data []byte) error {
		var chunk struct {
			Choices []struct {
				Delta struct {
					Content string `json:"content"`
				} `json:"delta"`
			} `json:"choices"`
			Usage *openAIUsage `json:"usage"`
		}
		if json.Unmarshal(data, &chunk) != nil {
			return nil
		}
		if chunk.Usage != nil {
			usage = Usage{InputTokens: chunk.Usage.PromptTokens, OutputTokens: chunk.Usage.CompletionTokens}
		}
		for _, c := range chunk.Choices {
			if c.Delta.Content != "" {
				if err := onDelta(c.Delta.Content); err != nil {
					return err
				}
			}
		}
		return nil
	})
	return usage, err
}

// ---- Anthropic ----

type anthropic struct {
	baseURL string
	apiKey  string
	http    *http.Client
}

type anthropicRequest struct {
	Model     string    `json:"model"`
	System    string    `json:"system,omitempty"`
	Messages  []Message `json:"messages"`
	MaxTokens int       `json:"max_tokens"`
	Stream    bool      `json:"stream,omitempty"`
}

// Current Claude models think before they answer, and the thinking counts
// against max_tokens: leave room for both. Usage is billed as generated.
const anthropicMinTokens = 16000

func (a *anthropic) request(req Request, stream bool) anthropicRequest {
	// Temperature is not sent: current Claude models reject sampling
	// parameters.
	r := anthropicRequest{
		Model:     req.Model,
		MaxTokens: max(req.MaxTokens, anthropicMinTokens),
		Stream:    stream,
	}
	var system []string
	for _, m := range req.Messages {
		if m.Role == "system" {
			system = append(system, m.Content)
		} else {
			r.Messages = append(r.Messages, m)
		}
	}
	r.System = strings.Join(system, "\n\n")
	return r
}

func (a *anthropic) headers() map[string]string {
	return map[string]string{"x-api-key": a.apiKey, "anthropic-version": "2023-06-01"}
}

func (a *anthropic) Complete(ctx context.Context, req Request) (string, Usage, error) {
	resp, err := post(ctx, a.http, a.baseURL+"/v1/messages", a.headers(), a.request(req, false))
	if err != nil {
		return "", Usage{}, err
	}
	defer resp.Body.Close()
	var out struct {
		StopReason string `json:"stop_reason"`
		Content    []struct {
			Type string `json:"type"`
			Text string `json:"text"`
		} `json:"content"`
		Usage struct {
			InputTokens  int64 `json:"input_tokens"`
			OutputTokens int64 `json:"output_tokens"`
		} `json:"usage"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		return "", Usage{}, err
	}
	usage := Usage{InputTokens: out.Usage.InputTokens, OutputTokens: out.Usage.OutputTokens}
	if out.StopReason == "refusal" {
		return "", usage, ErrDeclined
	}
	// Thinking blocks come first; only the text is the answer.
	var text strings.Builder
	for _, block := range out.Content {
		if block.Type == "text" {
			text.WriteString(block.Text)
		}
	}
	return text.String(), usage, nil
}

func (a *anthropic) Stream(ctx context.Context, req Request, onDelta func(string) error) (Usage, error) {
	resp, err := post(ctx, a.http, a.baseURL+"/v1/messages", a.headers(), a.request(req, true))
	if err != nil {
		return Usage{}, err
	}
	defer resp.Body.Close()
	var usage Usage
	declined := false
	err = sseData(resp.Body, func(data []byte) error {
		var event struct {
			Type  string `json:"type"`
			Delta struct {
				Type       string `json:"type"`
				Text       string `json:"text"`
				StopReason string `json:"stop_reason"`
			} `json:"delta"`
			Message struct {
				Usage struct {
					InputTokens int64 `json:"input_tokens"`
				} `json:"usage"`
			} `json:"message"`
			Usage struct {
				OutputTokens int64 `json:"output_tokens"`
			} `json:"usage"`
		}
		if json.Unmarshal(data, &event) != nil {
			return nil
		}
		switch event.Type {
		case "message_start":
			usage.InputTokens = event.Message.Usage.InputTokens
		case "content_block_delta":
			if event.Delta.Type == "text_delta" && event.Delta.Text != "" {
				return onDelta(event.Delta.Text)
			}
		case "message_delta":
			usage.OutputTokens = event.Usage.OutputTokens
			declined = event.Delta.StopReason == "refusal"
		}
		return nil
	})
	if err == nil && declined {
		err = ErrDeclined
	}
	return usage, err
}
