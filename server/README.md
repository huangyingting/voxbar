# VoxBar Cloud (server)

The Go service behind the app's AI features: email accounts, plans with a monthly AI allowance, Stripe billing, and the AI endpoints, which send each feature to the model configured for the caller's plan. The app's main AI capabilities (meeting notes, outputs, a subject's state, pre-meeting briefs) run here: the server owns their prompts, checks and repairs the model's JSON, and condenses long transcripts, so they can change without an app update. The server keeps token counts per feature and month, never the content.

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
| `VOXBAR_DATABASE_URL` (or `DATABASE_URL`) | – | Postgres; migrations run at startup. Required unless `VOXBAR_DEV=1`. |
| `VOXBAR_ADDR` | `:8080` | Listen address. |
| `VOXBAR_MODELS_CONFIG` | `config/models.yaml` | Providers, plans and routes (below). |
| `VOXBAR_PUBLIC_URL` | `https://voxbar.app` | Where Stripe sends people back after checkout. |
| `VOXBAR_AI_RPM` / `VOXBAR_AUTH_RPM` | 30 / 10 | Requests per minute per account (AI) and per IP (sign-in). |
| `VOXBAR_TRUST_PROXY` | off | `1` behind a load balancer: client IP from `X-Forwarded-For`. |
| `VOXBAR_METRICS_TOKEN` | – | Enables `GET /metrics` for `Authorization: Bearer <token>` (Prometheus text). |
| `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `STRIPE_PRICE_PRO` | – | Billing; upgrades are hidden in the app without them. |
| Model keys | – | Whatever `api_key_env` names in `models.yaml` (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`). |
| `AZURE_OPENAI_BASE_URL` | – | With [`config/models.azure.yaml`](config/models.azure.yaml): `https://<resource>.openai.azure.com/openai/v1`. |

### Models, plans and routes

[`config/models.yaml`](config/models.yaml) decides which model serves each feature:

- **providers**: `openai` type (any OpenAI-compatible chat completions API: OpenAI, DeepSeek, Groq, OpenRouter, vLLM…), `azure` (Azure OpenAI / Azure AI Foundry, below) or `anthropic`. `base_url_env` reads the URL from the environment instead of `base_url`; `reasoning_effort` (`low`, `medium`, `high`) is passed to reasoning models.
- **plans**: monthly token allowance and the features each plan includes (`"*"` = all). `free` is required; accounts without an active subscription use it.
- **routes**: `provider/model` per feature and plan. A feature without its own route uses `default`; a plan without an entry uses the `free` one.

Edit and restart to switch models; the app needs no update. Features the app sends: `summary`, `ask`, `dictation`, `notes`, `knowledge`, `catch_up`, `translate`, `polish`, `brief`, `skill`, `output`, `subject`.

### Azure OpenAI with Microsoft Entra ID

[`config/models.azure.yaml`](config/models.azure.yaml) runs every feature on an Azure deployment without keys. The server signs requests with `DefaultAzureCredential`: a managed identity or workload identity in Azure, `AZURE_CLIENT_ID` / `AZURE_TENANT_ID` / `AZURE_CLIENT_SECRET`, or `az login` on a developer machine. The identity needs the **Cognitive Services OpenAI User** role on the resource. Tokens are cached until five minutes before they expire.

```bash
AZURE_OPENAI_BASE_URL=https://<resource>.openai.azure.com/openai/v1 \
VOXBAR_MODELS_CONFIG=config/models.azure.yaml go run ./cmd/voxbar-server
```

Model names are deployment names. Azure providers send `max_completion_tokens` and no temperature, which reasoning models require. Set `api_key_env` on the provider to use a key instead.

## API

Errors are `{"error": {"code", "message", "request_id"}}`. Every response carries `X-Request-ID` (the app's own when it sends a valid one); the app shows its first characters as the reference a user can quote, and the same ID is in the server's log line for the request.

| Endpoint | |
| --- | --- |
| `POST /v1/auth/signup`, `POST /v1/auth/login` | `{email, password}` → `{access_token, refresh_token, expires_in}`. Codes: `invalid_email`, `weak_password` (not 8–72 characters), `email_taken`, `invalid_credentials`. |
| `POST /v1/auth/refresh` | `{refresh_token}` → new tokens. Refresh tokens rotate (the old one stops working) and last 60 days; only their hashes are stored. |
| `POST /v1/auth/logout` | `{refresh_token}` revokes it. |
| `GET /v1/account` | Email, plan, this month's usage and the plan's features. |
| `DELETE /v1/account` | Deletes the account, its tokens and its usage. |
| `POST /v1/ai/chat` | `{feature, messages: [{role, content}], max_tokens?, stream?}` → `{text, usage}`, or with `stream: true` server-sent events `{"delta": "…"}` … `{"done": true, "usage": …}`. Codes: `unknown_feature`, `upgrade_required` (403), `quota_exceeded` / `rate_limited` (429), `unavailable` (503: no model configured), `upstream_error` (502). |
| `POST /v1/ai/run` | `{capability, input}` → `{result, usage}`. Runs one of the app's AI capabilities with the server's prompts, and returns validated JSON (one repair attempt when the model's reply isn't). Capabilities, with the plan feature they count against: `notes` (`summary`): adaptive meeting notes with key facts, decisions, action items, suggested outputs and the meeting's subject; `output` (`output` for built-in outputs, `skill` for the user's own): a follow-up email, formal minutes, CRM update, flashcards… from one meeting or all of a subject's; `subject_state` (`subject`): where a customer, course or project stands; `prep_brief` (`brief`): a brief for the next meeting about a subject. Codes as for chat, plus `bad_request` (unknown capability or malformed input), `too_large` (413) and `bad_reply` (502: the model's answer stayed unusable). |
| `POST /v1/billing/checkout`, `POST /v1/billing/portal` | `{url}` of a Stripe Checkout page (upgrade to Pro) or the billing portal. |
| `POST /v1/billing/webhook` | Stripe events (`checkout.session.completed`, `customer.subscription.*`), signature-checked. Point a Stripe webhook here. |
| `POST /v1/feedback` | `{message, contact?, report?}` → `{id, reference}` (`FB-1A2B3C4D`). A problem report from the app; works signed out, and is tied to the account (and deleted with it) when signed in. At most 5 per IP in 10 minutes; message ≤ 5000 characters, report ≤ 512 KB. Codes: `empty`, `too_large`, `rate_limited`. |
| `POST /v1/telemetry` | Anonymous weekly statistics from apps whose users opted in (Settings › Privacy): `{install, period_start, period_end, app, platform, os, arch, lang, preset, counters, rtf, ops, errors}` → 204. A random install ID, no account, content or names; unknown fields, unknown counters and free-text labels are refused (`bad_request`). One row per install and week (sending again replaces it); 20 per IP an hour. |
| `GET /v1/status` | `{notice, min_app_version}` (set with `voxbar-server status`), for every app (no sign-in; cached 60 s). Apps older than `min_app_version` get `426 app_update_required` from sign-in and AI. |
| `GET /healthz` | Liveness, with the build's `version`. |
| `GET /readyz` | Readiness: 503 `not_ready` while the database doesn't answer. |
| `GET /metrics` | Prometheus metrics (with `VOXBAR_METRICS_TOKEN`; see Observe it). |

Authenticated endpoints take `Authorization: Bearer <access_token>`.

## Observe it

Running it in production (alerts, playbooks, backups, references users quote): [docs/OPERATIONS.md](../docs/OPERATIONS.md).

**Logs** are JSON lines on stdout, each with the build `version`. One `request` line per request (health checks and scrapes only when they fail):

| Field | |
| --- | --- |
| `request_id`, `trace_id` | The request, and the app operation it belongs to (from the app's W3C `traceparent`; retries share it). |
| `route`, `status`, `ms`, `error` | The route pattern (`POST /v1/ai/chat`), status, duration and error code. |
| `account`, `client` | The account ID, and the app's `X-VoxBar-Client` (`voxbar/1.4.57 (macos 15.1; arm64; zh)`). |
| `feature`, `provider`, `model`, `input_tokens`, `output_tokens`, `upstream_ms`, `first_token_ms`, `upstream_error` | AI requests: what ran on which model, its tokens and timings, and why the model failed. |

Levels: `ERROR` for the server's own 5xx (and recovered panics, with the stack), `WARN` for model failures and 429s, `INFO` otherwise. Request bodies, prompts, answers, emails and IP addresses are never logged.

**Metrics** (`GET /metrics`):

| Metric | Labels |
| --- | --- |
| `voxbar_http_requests_total` | `route`, `status`, `code` |
| `voxbar_http_request_duration_seconds` | `route` |
| `voxbar_http_requests_in_flight`, `voxbar_panics_total` | – |
| `voxbar_ai_requests_total` | `feature`, `model`, `outcome` (`ok` or the error code) |
| `voxbar_ai_tokens_total` | `feature`, `model`, `direction` |
| `voxbar_ai_upstream_seconds`, `voxbar_ai_first_token_seconds` | `model` |
| `voxbar_stripe_webhooks_total` | `type`, `outcome` |
| `voxbar_build_info` | `version`, `go` |

Released images are on GHCR: `ghcr.io/huangyingting/voxbar-server:<version>`, `:latest` (stable) and `:nightly`. They carry the release version. To build one yourself: `docker build --build-arg VERSION=1.4.60 .`. The image's HEALTHCHECK runs `voxbar-server healthcheck` (it asks `/readyz`). VoxBar Cloud runs on the WebStack VM; deploying, rollback and the playbooks are in [docs/OPERATIONS.md](../docs/OPERATIONS.md).

## Operator commands

Run against the database in `VOXBAR_DATABASE_URL` or `DATABASE_URL` (in a container: `docker compose exec web /voxbar-server feedback`):

| Command | |
| --- | --- |
| `voxbar-server feedback [-n 20]` | The newest problem reports: reference, time, account (or signed out), app version and platform, first line. |
| `voxbar-server feedback show FB-1A2B3C4D` | One report in full, with its diagnostic report. |
| `voxbar-server stats [-days 30]` | Accounts (new, plans, active this month) and AI requests and tokens per feature this month; then what opted-in apps reported: installs, versions and platforms, crash-free installs, failed recordings and transcriptions, decode speed per model, the most used operations with their failure rates, and error codes. |
| `voxbar-server status` | The notice and minimum app version the apps are told. |
| `voxbar-server status set -level warning -en "…" -zh "…" [-min-version 1.6.0]` | Sets them; every server picks the change up within seconds. `-no-notice` removes the notice, `-min-version ""` the minimum. |
| `voxbar-server status clear` | Removes both. |
| `voxbar-server healthcheck` | Exits 0 when the server in this container answers `/readyz` (the image's HEALTHCHECK). |

## Develop

```bash
go vet ./...
go test ./...                                   # in-memory store
VOXBAR_TEST_DATABASE_URL=postgres://…/empty_db go test ./...   # also against Postgres
```

`internal/api` (HTTP handlers), `internal/auth` (passwords, tokens), `internal/store` (memory + Postgres, `migrations/`), `internal/llm` (upstream clients, Entra ID tokens), `internal/capabilities` (the AI capabilities and their prompts), `internal/billing` (Stripe), `internal/config`.

The prompts live in [`internal/capabilities/prompts.json`](internal/capabilities/prompts.json), embedded in the server. The app keeps a copy for its own-key and on-device paths: after editing them, run `python3 ../app/tool/sync_ai_prompts.py` and `go test ./internal/capabilities -update` (which rewrites the golden prompts both sides test against).

Against a real model (Azure, with `az login` and access to the deployment):

```bash
VOXBAR_AZURE_LIVE=1 AZURE_OPENAI_BASE_URL=https://<resource>.openai.azure.com/openai/v1 \
AZURE_OPENAI_MODEL=<deployment> go test ./internal/llm ./internal/capabilities -run Live -v
```
