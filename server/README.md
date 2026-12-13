# VoxBar Cloud (server)

The Go service behind the app's AI features: email accounts, plans with a monthly AI allowance, Stripe billing, and one AI endpoint that sends each feature to the model configured for the caller's plan. The app sends the text a feature needs and gets the answer back; the server keeps token counts per feature and month, never the content.

## Run it

```bash
cp .env.example .env        # set VOXBAR_JWT_SECRET (openssl rand -hex 32) and a model API key
docker compose up --build   # Postgres + server on :8080
```

Without Docker: `VOXBAR_DEV=1 VOXBAR_JWT_SECRET=… OPENAI_API_KEY=… go run ./cmd/voxbar-server` uses an in-memory store (data is lost on restart).

## Configuration

| Variable | Default | |
| --- | --- | --- |
| `VOXBAR_JWT_SECRET` | – | Required, ≥ 32 characters. Signs access tokens (HS256, 1 hour). |
| `VOXBAR_DATABASE_URL` | – | Postgres; migrations run at startup. Required unless `VOXBAR_DEV=1`. |
| `VOXBAR_ADDR` | `:8080` | Listen address. |
| `VOXBAR_MODELS_CONFIG` | `config/models.yaml` | Providers, plans and routes (below). |
| `VOXBAR_PUBLIC_URL` | `https://voxbar.app` | Where Stripe sends people back after checkout. |
| `VOXBAR_AI_RPM` / `VOXBAR_AUTH_RPM` | 30 / 10 | Requests per minute per account (AI) and per IP (sign-in). |
| `VOXBAR_TRUST_PROXY` | off | `1` behind a load balancer: client IP from `X-Forwarded-For`. |
| `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `STRIPE_PRICE_PRO` | – | Billing; upgrades are hidden in the app without them. |
| Model keys | – | Whatever `api_key_env` names in `models.yaml` (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`). |

### Models, plans and routes

[`config/models.yaml`](config/models.yaml) decides which model serves each feature:

- **providers**: `openai` type (any OpenAI-compatible chat completions API: OpenAI, Azure, DeepSeek, Groq, OpenRouter, vLLM…) or `anthropic`.
- **plans**: monthly token allowance and the features each plan includes (`"*"` = all). `free` is required; accounts without an active subscription use it.
- **routes**: `provider/model` per feature and plan. A feature without its own route uses `default`; a plan without an entry uses the `free` one.

Edit and restart to switch models; the app needs no update. Features the app sends: `summary`, `ask`, `dictation`, `notes`, `knowledge`, `catch_up`, `translate`, `polish`, `brief`, `skill`.

## API

Errors are `{"error": {"code", "message"}}`.

| Endpoint | |
| --- | --- |
| `POST /v1/auth/signup`, `POST /v1/auth/login` | `{email, password}` → `{access_token, refresh_token, expires_in}`. Codes: `invalid_email`, `weak_password` (not 8–72 characters), `email_taken`, `invalid_credentials`. |
| `POST /v1/auth/refresh` | `{refresh_token}` → new tokens. Refresh tokens rotate (the old one stops working) and last 60 days; only their hashes are stored. |
| `POST /v1/auth/logout` | `{refresh_token}` revokes it. |
| `GET /v1/account` | Email, plan, this month's usage and the plan's features. |
| `DELETE /v1/account` | Deletes the account, its tokens and its usage. |
| `POST /v1/ai/chat` | `{feature, messages: [{role, content}], max_tokens?, stream?}` → `{text, usage}`, or with `stream: true` server-sent events `{"delta": "…"}` … `{"done": true, "usage": …}`. Codes: `unknown_feature`, `upgrade_required` (403), `quota_exceeded` / `rate_limited` (429), `unavailable` (503: no model configured), `upstream_error` (502). |
| `POST /v1/billing/checkout`, `POST /v1/billing/portal` | `{url}` of a Stripe Checkout page (upgrade to Pro) or the billing portal. |
| `POST /v1/billing/webhook` | Stripe events (`checkout.session.completed`, `customer.subscription.*`), signature-checked. Point a Stripe webhook here. |
| `GET /healthz` | Liveness. |

Authenticated endpoints take `Authorization: Bearer <access_token>`.

## Develop

```bash
go vet ./...
go test ./...                                   # in-memory store
VOXBAR_TEST_DATABASE_URL=postgres://…/empty_db go test ./...   # also against Postgres
```

`internal/api` (HTTP handlers), `internal/auth` (passwords, tokens), `internal/store` (memory + Postgres, `migrations/`), `internal/llm` (upstream clients), `internal/billing` (Stripe), `internal/config`.
