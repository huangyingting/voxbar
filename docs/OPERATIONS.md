# Operating VoxBar Cloud

How to run, watch and fix the server in [`server/`](../server/README.md) once people depend on it. The README has the configuration, the API and the log and metric reference; this page is what to do with them.

## What runs

VoxBar Cloud runs at **https://voxbar.genisisiq.com** on the WebStack VM ([huangyingting/webstack](https://github.com/huangyingting/webstack)), next to the other services there.

| Part | Notes |
| --- | --- |
| `voxbar-server` container | App `voxbar` in `/data/apps/voxbar` (Docker Compose, port 8080 inside, `127.0.0.1:10009` on the VM). Caddy terminates TLS and proxies to it (`VOXBAR_TRUST_PROXY=1`). The image's HEALTHCHECK asks `/readyz`. |
| Postgres | The VM's Postgres, with a database and role of its own (`DATABASE_URL` in the root-only `app.env`). Holds accounts, refresh-token hashes, monthly token counts per feature, problem reports, opted-in app statistics, and the service notice. Never notes, transcripts, prompts or answers. Migrations run at startup and only go forward. WebStack backs it up daily to Blob storage. |
| Model providers | Whatever the models config routes to (`VOXBAR_MODELS_CONFIG`, one of the files in `server/config/`): OpenAI-compatible, Azure OpenAI with Entra ID, Anthropic. |
| Stripe | Checkout, the billing portal and the webhook that sets plans. Optional. |
| Configuration | The `APPLICATION_ENV` secret of the repository's **production** environment (`KEY=VALUE` lines), merged into `app.env` on every deploy: `VOXBAR_JWT_SECRET`, `VOXBAR_METRICS_TOKEN`, `VOXBAR_PUBLIC_URL`, `VOXBAR_TRUST_PROXY`, model keys (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, …), Stripe keys. |

**Operator commands** run inside the container, which has the database URL:

```bash
ssh -p 22222 azadmin@voxbar.genisisiq.com
cd /data/apps/voxbar
sudo docker compose exec web /voxbar-server status           # or: feedback, stats, help
sudo docker compose logs --since 1h web | grep '"msg":"request"'
```

Without SSH, the same through Azure: `az vm run-command invoke -g WebStack -n WebStack --command-id RunShellScript --scripts "cd /data/apps/voxbar && docker compose exec -T web /voxbar-server status"`.

## Deploy

Releases deploy themselves: merging the Release PR publishes `ghcr.io/huangyingting/voxbar-server:<version>` (with an SBOM and a build-provenance attestation), and [`deploy-vm.yml`](../.github/workflows/deploy-vm.yml) then

1. scans the image with Trivy (a fixable critical vulnerability stops the deploy);
2. deploys it with WebStack's reusable workflow, which creates the app the first time (database, compose, Caddy route) and rolls the container back by itself if the new one doesn't become healthy;
3. checks the live site: `/healthz` reports the new version with an `X-Request-ID`, `/readyz` and `/v1/status` answer, and `/metrics` is closed without the token.

Schema changes are additive (a column or table is never dropped in the release that stops using it), so the previous version runs on the newer schema.

**Rollback or redeploy:** Actions › *Deploy VoxBar Cloud* › *Run workflow*, with the image of the release to run (for example `ghcr.io/huangyingting/voxbar-server:1.6.0`). The same picks up a changed `APPLICATION_ENV`.

**Setup** (done once, 2026-12-15):

- Azure: the managed identity `webstack-gh-voxbar` in the `WebStack` resource group, federated with this repository's `production` environment, with the *webstack VM deployment* role on the VM.
- DNS: `voxbar.genisisiq.com` A record → the VM (20.205.158.10).
- GitHub, environment `production` (deployments from `main` only): variables `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, `AZURE_RESOURCE_GROUP=WebStack`, `AZURE_VM_NAME=WebStack`, `APP_NAME=voxbar`; secret `APPLICATION_ENV`. Repository variable `VM_DEPLOY_ENABLED=true` (set it to `false` to stop deploying).

## Watch

Scrape `https://voxbar.genisisiq.com/metrics` (job `voxbar`) with `Authorization: Bearer $VOXBAR_METRICS_TOKEN`. The alerts below are ready to load as Prometheus rules in [`server/deploy/prometheus/alerts.yml`](../server/deploy/prometheus/alerts.yml) (CI checks them with `promtool`, including unit tests). On Azure Monitor, use them with Azure Monitor managed service for Prometheus.

| Alert | Expression (PromQL) | Meaning |
| --- | --- | --- |
| Server errors | `sum(rate(voxbar_http_requests_total{status=~"5..",code!~"upstream_error\|bad_reply"}[5m])) / sum(rate(voxbar_http_requests_total[5m])) > 0.005` for 10m | Our own failures (database, bugs). |
| Model failing | `sum by (model) (rate(voxbar_ai_requests_total{outcome=~"upstream_error\|bad_reply"}[10m])) / sum by (model) (rate(voxbar_ai_requests_total[10m])) > 0.05` | A provider is down or returning junk: see *Model provider outage*. |
| Model slow | `histogram_quantile(0.95, sum by (le, model) (rate(voxbar_ai_upstream_seconds_bucket[15m]))) > 45` | Notes take too long; consider another model. |
| Streams slow to start | `histogram_quantile(0.95, sum by (le, model) (rate(voxbar_ai_first_token_seconds_bucket[15m]))) > 6` | Ask AI and dictation feel stuck. |
| Panics | `increase(voxbar_panics_total[15m]) > 0` | A bug: the log has the stack (`msg="panic"`). |
| Webhooks failing | `increase(voxbar_stripe_webhooks_total{outcome="failed"}[1h]) > 0` | Plans may not match payments: see *Stripe*. |
| Not ready | the container is unhealthy (`docker compose ps`) | Postgres is unreachable. |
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
2. Tell the users (the apps show it within a minute):
   ```bash
   sudo docker compose exec web /voxbar-server status set -level warning \
     -en "AI notes are slow right now. Recording and transcription work as usual." \
     -zh "AI 纪要当前较慢，录音和转写不受影响。"
   ```
3. Route the affected features to another provider or model in `server/config/` and release, or point `VOXBAR_MODELS_CONFIG` at another config file in `APPLICATION_ENV` and redeploy. The apps need no update.
4. When it is over, remove the notice: `voxbar-server status set -no-notice`.

### Rotating keys

- Keys live in the `APPLICATION_ENV` secret: edit it, then redeploy the current image (*Run workflow*).
- **`VOXBAR_JWT_SECRET`**: change it and redeploy. Access tokens (1 hour) signed with the old secret stop working; the apps refresh them with their refresh tokens (stored hashed, not affected), so nobody is signed out.
- **Model API keys**: set the new key, redeploy, revoke the old one at the provider.
- **Stripe**: roll the secret key and the webhook signing secret together (`STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`), redeploy, send a test event from the Stripe dashboard and check `voxbar_stripe_webhooks_total{outcome="ok"}`.
- **Leaked database credentials**: rotate the role's password with WebStack's database tools, update `app.env`, restart the app.

### Abuse or a cost spike

1. `voxbar_ai_tokens_total` by feature shows what grew; the `request` lines (`account`, `feature`, `input_tokens`) show who.
2. Lower `VOXBAR_AI_RPM` (per account) or `VOXBAR_AUTH_RPM` (per IP) in `APPLICATION_ENV` and redeploy, or a plan's `monthly_tokens` in the models config and release.
3. An abusive account can be removed with `DELETE FROM accounts WHERE id = '…'` in its database (`sudo -u postgres psql voxbar` on the VM; its tokens, usage and reports go with it).

### Stripe webhook failures

`voxbar_stripe_webhooks_total{outcome="failed"}` and `request` lines for `POST /v1/billing/webhook` with `upstream_error` say why (usually the database). Stripe retries for three days; after fixing the cause you can resend from the dashboard. To set a plan by hand: `UPDATE accounts SET plan = 'pro', plan_expires_at = '…' WHERE stripe_customer_id = 'cus_…'`.

### Database

- **Backups**: WebStack's daily logical backups of the whole Postgres instance, uploaded to Blob storage (see the WebStack README for the schedule and retention). Test a restore every quarter.
- **Restore**: with WebStack's database tools, into the `voxbar` database, then restart the app. Refresh tokens issued after the backup are lost, so those users sign in again.
- **Housekeeping** (suggested, monthly):
  ```sql
  DELETE FROM refresh_tokens WHERE expires_at < now();
  DELETE FROM feedback WHERE created_at < now() - interval '180 days';
  DELETE FROM telemetry WHERE period_start < now() - interval '13 months';
  ```

### Forcing an app update

When an API change breaks old apps: `voxbar-server status set -min-version 1.6.0`. Older apps then:

- are told to update in the notes list;
- get `426 app_update_required` from sign-in and the AI endpoints.

Recording, transcription and notes keep working on the device, and signing out and deleting the account still work. Development builds (`voxbar/dev`) are exempt.

## Privacy obligations

- Deleting an account (in the app, or `DELETE /v1/account`) removes it with its refresh tokens, usage counts and problem reports.
- App statistics are anonymous: a random install ID that the app resets when the user turns sharing off and on, and that is never linked to an account. They are only sent after the user opts in, and the app shows exactly what is sent.
- Problem reports contain what the user wrote and, if they chose, a diagnostic report without notes, transcripts or audio. Keep them no longer than needed (see Housekeeping).
- Logs carry account IDs but never email addresses, IP addresses, prompts or answers. Docker keeps at most 30 MB per container (WebStack's log rotation), well inside the 30 days the privacy policy allows.
- The [privacy policy](legal/privacy.md) promises these retention periods (logs 30 days, problem reports 180 days, statistics 13 months); change it before changing them.
