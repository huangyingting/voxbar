# Operating VoxBar Cloud

How to run, watch and fix the server in [`server/`](../server/README.md) once people depend on it. The README has the configuration, the API and the log and metric reference; this page is what to do with them.

## What runs

| Part | Notes |
| --- | --- |
| `voxbar-server` container | Stateless; any number of instances behind a load balancer (TLS there, `VOXBAR_TRUST_PROXY=1`). Rate limits are per instance, so N instances allow N times the configured rate. |
| Postgres | Accounts, refresh-token hashes, monthly token counts per feature, problem reports, opted-in app statistics. Never notes, transcripts, prompts or answers. Migrations run at startup and only go forward. |
| Model providers | Whatever `config/models.yaml` routes to (OpenAI-compatible, Azure OpenAI with Entra ID, Anthropic). |
| Stripe | Checkout, the billing portal and the webhook that sets plans. Optional. |
| Status file | `VOXBAR_STATUS_FILE`: the notice and minimum app version the apps are told; re-read within seconds of a change. |

## Deploy

CI publishes the server image with every release (see [RELEASING.md](RELEASING.md)): `ghcr.io/huangyingting/voxbar-server:<version>`, plus `:nightly` for nightly builds and `:latest` for stable ones. Each image carries an SBOM and has a build-provenance attestation (`gh attestation verify oci://ghcr.io/huangyingting/voxbar-server:<version> -R huangyingting/voxbar`). Production runs stable versions only. The version is in every log line, `/healthz` and `voxbar_build_info`.

### On Azure (the template)

[`server/deploy/azure/main.bicep`](../server/deploy/azure/main.bicep) describes one environment (`staging` or `production`). It creates:

- Log Analytics, keeping logs 30 days as the privacy policy says;
- the Container Apps environment and app, with probes on `/healthz` and `/readyz` and 1 to 3 replicas;
- a managed identity for Azure OpenAI with Entra ID;
- Postgres Flexible Server, with point-in-time backups for 7 days (staging) or 30 days (production);
- a file share holding the status file.

CI builds and lints the template on every push.

```bash
az group create -n voxbar-production -l eastus2
az deployment group create -g voxbar-production -f server/deploy/azure/main.bicep -p \
  environmentName=production \
  jwtSecret="$(openssl rand -hex 32)" \
  postgresPassword="<a strong password>" \
  metricsToken="$(openssl rand -hex 16)" \
  modelKeys='{"OPENAI_API_KEY": "sk-…", "ANTHROPIC_API_KEY": "sk-ant-…"}' \
  stripeSecretKey=… stripeWebhookSecret=… stripePricePro=price_… \
  publicUrl=https://cloud.voxbar.app
```

- Keep the generated secrets in your password manager: the template sets them, but there is no other copy.
- The outputs give the app's address (`url`), the managed identity (`identityPrincipalId`) and the status share. For Azure OpenAI with Entra ID, grant the identity *Cognitive Services OpenAI User* on the resource, and pick a models config that uses it (`modelsConfig=/config/models.azure.yaml`).
- Point your domain at the app (`az containerapp hostname add` / `bind`). Point Stripe's webhook at `https://<domain>/v1/billing/webhook`.
- **Status file**: upload `status.json` to the status share (`az storage file upload --share-name voxbar-status …`). The server reads it within seconds; an empty `{}` clears the notice.
- **Private networking**: the template opens Postgres to Azure services only. For a private network, put the environment and Postgres in a virtual network.

### Elsewhere

1. Run the image with at least `VOXBAR_JWT_SECRET`, `VOXBAR_DATABASE_URL` and a model key (README › Configuration). Set `VOXBAR_METRICS_TOKEN` to enable `/metrics`, and `VOXBAR_STATUS_FILE` (a mounted file) to be able to post notices.
2. Probes: liveness `GET /healthz`, readiness `GET /readyz` (503 while Postgres doesn't answer).
3. Roll out one instance first, watch its 5xx and model errors for ten minutes, then the rest.

**Rollback:** run the previous image (`az containerapp update … --image ghcr.io/huangyingting/voxbar-server:<previous>`, or re-run the previous release's *Deploy VoxBar Cloud* job). Schema changes are additive (a column or table is never dropped in the release that stops using it), so the previous version runs on the newer schema.

### Continuous deployment

The workflow's *Deploy VoxBar Cloud* job updates the container app after each published release: **staging** gets every nightly, **production** every stable release. Then it waits until `/healthz` reports the new version and `/readyz` answers. It signs in to Azure with OpenID Connect, so no Azure password is stored in GitHub. Until the variables below exist, the job is skipped.

One-time setup, after deploying the template to both environments:

```bash
APP_ID=$(az ad app create --display-name voxbar-github-deploy --query appId -o tsv)
az ad sp create --id "$APP_ID"
for env in staging production; do
  az ad app federated-credential create --id "$APP_ID" --parameters "{
    \"name\": \"voxbar-$env\",
    \"issuer\": \"https://token.actions.githubusercontent.com\",
    \"subject\": \"repo:huangyingting/voxbar:environment:$env\",
    \"audiences\": [\"api://AzureADTokenExchange\"]}"
  az role assignment create --assignee "$APP_ID" --role Contributor \
    --scope "$(az group show -n voxbar-$env --query id -o tsv)"
done

gh variable set AZURE_CLIENT_ID --body "$APP_ID"
gh variable set AZURE_TENANT_ID --body "$(az account show --query tenantId -o tsv)"
gh variable set AZURE_SUBSCRIPTION_ID --body "$(az account show --query id -o tsv)"
for env in staging production; do
  gh variable set CONTAINERAPP_NAME --env "$env" --body "voxbar-$env"
  gh variable set CONTAINERAPP_RESOURCE_GROUP --env "$env" --body "voxbar-$env"
  gh variable set CLOUD_URL --env "$env" --body "https://<the environment's address>"
done
```

In the repository's **Settings › Environments › production**, add yourself as a required reviewer, so a stable release waits for your approval before it reaches production.

## Watch

Scrape `/metrics` (job `voxbar`) with `Authorization: Bearer $VOXBAR_METRICS_TOKEN`. The alerts below are ready to load as Prometheus rules in [`server/deploy/prometheus/alerts.yml`](../server/deploy/prometheus/alerts.yml) (CI checks them with `promtool`, including unit tests). On Azure Monitor, use them with Azure Monitor managed service for Prometheus.

| Alert | Expression (PromQL) | Meaning |
| --- | --- | --- |
| Server errors | `sum(rate(voxbar_http_requests_total{status=~"5..",code!~"upstream_error\|bad_reply"}[5m])) / sum(rate(voxbar_http_requests_total[5m])) > 0.005` for 10m | Our own failures (database, bugs). |
| Model failing | `sum by (model) (rate(voxbar_ai_requests_total{outcome=~"upstream_error\|bad_reply"}[10m])) / sum by (model) (rate(voxbar_ai_requests_total[10m])) > 0.05` | A provider is down or returning junk: see *Model provider outage*. |
| Model slow | `histogram_quantile(0.95, sum by (le, model) (rate(voxbar_ai_upstream_seconds_bucket[15m]))) > 45` | Notes take too long; consider another model. |
| Streams slow to start | `histogram_quantile(0.95, sum by (le, model) (rate(voxbar_ai_first_token_seconds_bucket[15m]))) > 6` | Ask AI and dictation feel stuck. |
| Panics | `increase(voxbar_panics_total[15m]) > 0` | A bug: the log has the stack (`msg="panic"`). |
| Webhooks failing | `increase(voxbar_stripe_webhooks_total{outcome="failed"}[1h]) > 0` | Plans may not match payments: see *Stripe*. |
| Not ready | readiness probe failing | Postgres is unreachable. |
| Abuse | `sum(rate(voxbar_http_requests_total{code="rate_limited"}[5m])) > 1` | Someone is hammering sign-in or AI. |

Token use per feature and model (`voxbar_ai_tokens_total`) is the cost: graph it, and compare with `voxbar-server stats`.

## Look into a problem

Users quote one of three references:

- **`FB-1A2B3C4D`**: a problem report. `voxbar-server feedback show FB-1A2B3C4D` prints their words, the app version and platform, and their diagnostic report. `voxbar-server feedback` lists the newest.
- **`(ref 3f9a1c2b)`** after a failed AI request: the start of the request ID. Search the logs for `request_id` starting with it. The `request` line has the route, account, app version, feature, model, tokens, timings and `upstream_error`. Its `trace_id` finds the other requests of the same user operation (retries).
- **A crash or "it stopped transcribing"**: transcription runs on the device, so the server has nothing. Ask for a problem report: it carries the app's recent operations, errors, native crash record and the last recording's performance.

`voxbar-server stats -days 7` shows whether a problem is widespread: failing operations, crash-free installs and error codes, from the apps whose users share statistics.

## Playbooks

### Model provider outage or slowness

1. Confirm: *Model failing* or *Model slow* fires; `request` lines for that model have `upstream_error` (the provider's status and message).
2. Tell the users: write the status file:
   ```json
   {"notice": {"level": "warning", "en": "AI notes are slow right now. Recording and transcription work as usual.", "zh": "AI 纪要当前较慢，录音和转写不受影响。"}}
   ```
3. Move the affected routes to another provider or model in `config/models.yaml` and restart (rolling). The apps need no update.
4. When it is over, move the routes back if you want, and remove the notice (empty `{}`).

### Rotating keys

- **`VOXBAR_JWT_SECRET`**: change it and restart. Access tokens (1 hour) signed with the old secret stop working; the apps refresh them with their refresh tokens (stored hashed, not affected), so nobody is signed out.
- **Model API keys**: set the new key, restart, revoke the old one at the provider.
- **Stripe**: roll the secret key and the webhook signing secret together (`STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`), restart, send a test event from the Stripe dashboard and check `voxbar_stripe_webhooks_total{outcome="ok"}`.
- **Leaked database credentials**: rotate in Postgres, update `VOXBAR_DATABASE_URL`, restart.

### Abuse or a cost spike

1. `voxbar_ai_tokens_total` by feature shows what grew; the `request` lines (`account`, `feature`, `input_tokens`) show who.
2. Lower `VOXBAR_AI_RPM` (per account) or `VOXBAR_AUTH_RPM` (per IP), or a plan's `monthly_tokens` in `models.yaml`, and restart.
3. An abusive account can be removed with `DELETE FROM accounts WHERE id = '…'` (its tokens, usage and reports go with it).

### Stripe webhook failures

`voxbar_stripe_webhooks_total{outcome="failed"}` and `request` lines for `POST /v1/billing/webhook` with `upstream_error` say why (usually the database). Stripe retries for three days; after fixing the cause you can resend from the dashboard. To set a plan by hand: `UPDATE accounts SET plan = 'pro', plan_expires_at = '…' WHERE stripe_customer_id = 'cus_…'`.

### Database

- **Backups**: use the provider's point-in-time recovery, or `pg_dump` daily and keep 30 days. Test a restore every quarter.
- **Restore**: restore into a new database, point `VOXBAR_DATABASE_URL` at it and restart. Refresh tokens issued after the backup are lost, so those users sign in again.
- **Housekeeping** (suggested, monthly):
  ```sql
  DELETE FROM refresh_tokens WHERE expires_at < now();
  DELETE FROM feedback WHERE created_at < now() - interval '180 days';
  DELETE FROM telemetry WHERE period_start < now() - interval '13 months';
  ```

### Forcing an app update

When an API change breaks old apps, set `"min_app_version": "1.4.60"` in the status file. Older apps then:

- are told to update in the notes list;
- get `426 app_update_required` from sign-in and the AI endpoints.

Recording, transcription and notes keep working on the device, and signing out and deleting the account still work. Development builds (`voxbar/dev`) are exempt.

## Privacy obligations

- Deleting an account (in the app, or `DELETE /v1/account`) removes it with its refresh tokens, usage counts and problem reports.
- App statistics are anonymous: a random install ID that the app resets when the user turns sharing off and on, and that is never linked to an account. They are only sent after the user opts in, and the app shows exactly what is sent.
- Problem reports contain what the user wrote and, if they chose, a diagnostic report without notes, transcripts or audio. Keep them no longer than needed (see Housekeeping).
- Logs carry account IDs but never email addresses, IP addresses, prompts or answers. Keep them 30 days.
- The [privacy policy](legal/privacy.md) promises these retention periods (logs 30 days, problem reports 180 days, statistics 13 months); change it before changing them.
