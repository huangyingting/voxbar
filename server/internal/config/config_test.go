package config

import (
	"strings"
	"testing"
)

func TestRouteFallsBackToDefaultAndFree(t *testing.T) {
	t.Setenv("UP_KEY", "secret")
	m, err := ParseModels([]byte(`
providers:
  up: {type: openai, base_url: "https://up.example/v1/", api_key_env: UP_KEY}
plans:
  free: {monthly_tokens: 10, features: [summary]}
  pro: {monthly_tokens: 100, features: ["*"]}
routes:
  default: {free: up/small, pro: up/large}
  translate: {pro: up/fast}
`))
	if err != nil {
		t.Fatal(err)
	}
	if p := m.Providers["up"]; p.APIKey != "secret" || p.BaseURL != "https://up.example/v1" {
		t.Fatalf("provider: %+v", p)
	}
	for _, c := range []struct{ feature, plan, model string }{
		{"summary", "free", "small"},
		{"summary", "pro", "large"},
		{"translate", "pro", "fast"},
		{"summary", "team", "small"}, // unknown plan: the free entry
	} {
		if _, model, ok := m.Route(c.feature, c.plan); !ok || model != c.model {
			t.Errorf("%s/%s: %q", c.feature, c.plan, model)
		}
	}
	if !m.Plans["pro"].Includes("anything") || m.Plans["free"].Includes("translate") {
		t.Error("plan features")
	}
}

func TestParseModelsRejectsMistakes(t *testing.T) {
	for name, yaml := range map[string]string{
		"no free plan":     "plans: {pro: {}}\nroutes: {default: {}}",
		"no default route": "plans: {free: {}}\nroutes: {}",
		"unknown type":     "providers: {x: {type: grpc}}\nplans: {free: {}}\nroutes: {default: {}}",
		"unknown provider": "plans: {free: {}}\nroutes: {default: {free: nope/m}}",
		"not provider/model": "providers: {x: {type: openai}}\nplans: {free: {}}\n" +
			"routes: {default: {free: justamodel}}",
	} {
		if _, err := ParseModels([]byte(yaml)); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestShippedModelsConfigParses(t *testing.T) {
	m, err := LoadModels("../../config/models.yaml")
	if err != nil {
		t.Fatal(err)
	}
	for _, plan := range []string{"free", "pro"} {
		if _, _, ok := m.Route("summary", plan); !ok {
			t.Errorf("no route for summary on %s", plan)
		}
	}
	if !strings.HasPrefix(m.Providers["openai"].BaseURL, "https://") {
		t.Error("openai base URL")
	}
}
