// Package config loads the server settings from the environment and the
// model routing (which model serves which feature on which plan) from YAML.
package config

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"

	"gopkg.in/yaml.v3"
)

// Config is everything the server needs to run.
type Config struct {
	Addr        string
	DatabaseURL string
	// Dev allows an in-memory store and a generated JWT secret.
	Dev bool
	// PublicURL is where users land after checkout (the app's web page).
	PublicURL string

	JWTSecret       []byte
	AccessTokenTTL  time.Duration
	RefreshTokenTTL time.Duration

	// Requests per minute per account for AI calls, and per IP for sign-in.
	AIRequestsPerMinute   int
	AuthRequestsPerMinute int

	// MetricsToken guards /metrics (Authorization: Bearer); without one
	// there is no /metrics.
	MetricsToken string
	// StatusFile is the JSON notice and minimum app version the apps are
	// told (GET /v1/status); re-read when it changes.
	StatusFile string

	Stripe Stripe
	Models Models
}

// Stripe holds the billing settings; billing is off without a secret key.
type Stripe struct {
	SecretKey     string
	WebhookSecret string
	PriceID       string // the Pro subscription price
	BaseURL       string
}

// Enabled reports whether checkout and the billing portal are available.
func (s Stripe) Enabled() bool { return s.SecretKey != "" && s.PriceID != "" }

// Models is the YAML routing file: providers, plans and routes.
type Models struct {
	Providers map[string]Provider `yaml:"providers"`
	Plans     map[string]Plan     `yaml:"plans"`
	// Routes maps a feature (or "default") to the model each plan uses,
	// written "provider/model".
	Routes map[string]map[string]string `yaml:"routes"`
}

// Provider is an upstream model API.
type Provider struct {
	// Type is "openai" (any OpenAI-compatible API), "azure" (Azure OpenAI /
	// Azure AI Foundry, OpenAI v1 API) or "anthropic".
	Type    string `yaml:"type"`
	BaseURL string `yaml:"base_url"`
	// BaseURLEnv names a variable that overrides BaseURL (deployment
	// specific endpoints stay out of this file).
	BaseURLEnv string `yaml:"base_url_env"`
	APIKeyEnv  string `yaml:"api_key_env"`
	// Auth "entra" signs Azure requests with Microsoft Entra ID (managed
	// identity, workload identity, environment credentials or `az login`)
	// when no API key is set.
	Auth string `yaml:"auth"`
	// ReasoningEffort ("low", "medium", "high") for models that reason.
	ReasoningEffort string `yaml:"reasoning_effort"`
	// APIKey is resolved from APIKeyEnv at load time.
	APIKey string `yaml:"-"`
}

// Plan is what an account may use each month.
type Plan struct {
	MonthlyTokens int64 `yaml:"monthly_tokens"`
	// Features lists the features the plan includes; "*" means all.
	Features []string `yaml:"features"`
}

// Includes reports whether the plan offers feature.
func (p Plan) Includes(feature string) bool {
	for _, f := range p.Features {
		if f == "*" || f == feature {
			return true
		}
	}
	return false
}

// Load reads the configuration from the environment.
func Load() (Config, error) {
	c := Config{
		Addr:                  env("VOXBAR_ADDR", ":8080"),
		DatabaseURL:           os.Getenv("VOXBAR_DATABASE_URL"),
		Dev:                   os.Getenv("VOXBAR_DEV") == "1",
		PublicURL:             strings.TrimRight(env("VOXBAR_PUBLIC_URL", "https://voxbar.app"), "/"),
		AccessTokenTTL:        time.Hour,
		RefreshTokenTTL:       60 * 24 * time.Hour,
		AIRequestsPerMinute:   envInt("VOXBAR_AI_RPM", 30),
		AuthRequestsPerMinute: envInt("VOXBAR_AUTH_RPM", 10),
		MetricsToken:          os.Getenv("VOXBAR_METRICS_TOKEN"),
		StatusFile:            os.Getenv("VOXBAR_STATUS_FILE"),
		Stripe: Stripe{
			SecretKey:     os.Getenv("STRIPE_SECRET_KEY"),
			WebhookSecret: os.Getenv("STRIPE_WEBHOOK_SECRET"),
			PriceID:       os.Getenv("STRIPE_PRICE_PRO"),
			BaseURL:       env("STRIPE_API_BASE", "https://api.stripe.com"),
		},
	}
	secret := os.Getenv("VOXBAR_JWT_SECRET")
	switch {
	case len(secret) >= 32:
		c.JWTSecret = []byte(secret)
	case c.Dev:
		b := make([]byte, 32)
		if _, err := rand.Read(b); err != nil {
			return c, err
		}
		c.JWTSecret = []byte(hex.EncodeToString(b))
	default:
		return c, fmt.Errorf("VOXBAR_JWT_SECRET must be at least 32 characters")
	}
	if c.DatabaseURL == "" && !c.Dev {
		return c, fmt.Errorf("VOXBAR_DATABASE_URL is required (or VOXBAR_DEV=1 for an in-memory store)")
	}
	models, err := LoadModels(env("VOXBAR_MODELS_CONFIG", "config/models.yaml"))
	if err != nil {
		return c, err
	}
	c.Models = models
	return c, nil
}

// LoadModels reads and checks a routing file.
func LoadModels(path string) (Models, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return Models{}, fmt.Errorf("models config: %w", err)
	}
	return ParseModels(data)
}

// ParseModels parses a routing file and resolves provider API keys.
func ParseModels(data []byte) (Models, error) {
	var m Models
	if err := yaml.Unmarshal(data, &m); err != nil {
		return m, fmt.Errorf("models config: %w", err)
	}
	if _, ok := m.Plans["free"]; !ok {
		return m, fmt.Errorf("models config: a \"free\" plan is required")
	}
	if _, ok := m.Routes["default"]; !ok {
		return m, fmt.Errorf("models config: a \"default\" route is required")
	}
	for name, p := range m.Providers {
		if p.Type != "openai" && p.Type != "azure" && p.Type != "anthropic" {
			return m, fmt.Errorf("models config: provider %q has unknown type %q", name, p.Type)
		}
		if p.Auth != "" && p.Auth != "entra" {
			return m, fmt.Errorf("models config: provider %q has unknown auth %q", name, p.Auth)
		}
		if p.APIKeyEnv != "" {
			p.APIKey = os.Getenv(p.APIKeyEnv)
		}
		if p.BaseURLEnv != "" {
			if v := os.Getenv(p.BaseURLEnv); v != "" {
				p.BaseURL = v
			}
		}
		p.BaseURL = strings.TrimRight(p.BaseURL, "/")
		m.Providers[name] = p
	}
	for feature, byPlan := range m.Routes {
		for plan, target := range byPlan {
			provider, _, ok := strings.Cut(target, "/")
			if !ok {
				return m, fmt.Errorf("models config: route %s/%s %q is not provider/model", feature, plan, target)
			}
			if _, ok := m.Providers[provider]; !ok {
				return m, fmt.Errorf("models config: route %s/%s uses unknown provider %q", feature, plan, provider)
			}
		}
	}
	return m, nil
}

// Route returns the provider and model serving feature on plan: the
// feature's own route, else the default route; the plan's entry, else the
// free plan's.
func (m Models) Route(feature, plan string) (provider, model string, ok bool) {
	for _, key := range []string{feature, "default"} {
		byPlan, found := m.Routes[key]
		if !found {
			continue
		}
		for _, p := range []string{plan, "free"} {
			if target, found := byPlan[p]; found {
				provider, model, _ = strings.Cut(target, "/")
				return provider, model, true
			}
		}
	}
	return "", "", false
}

func env(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func envInt(key string, fallback int) int {
	if v, err := strconv.Atoi(os.Getenv(key)); err == nil && v > 0 {
		return v
	}
	return fallback
}
