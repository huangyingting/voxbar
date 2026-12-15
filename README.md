# VoxBar

AI meeting notes for Windows, macOS, Linux, Android and iOS. Speech recognition runs on the device; summaries, questions and the other AI features run on **VoxBar Cloud** (or on your own API key).

| Directory | What it is |
| --- | --- |
| [`app/`](app/README.md) | The Flutter app: recording, on-device speech models (ASR, VAD, speaker separation), notes, tasks, calendar, knowledge. |
| [`server/`](server/README.md) | VoxBar Cloud, a Go service: accounts (email + password), plans and monthly AI allowances, Stripe billing, and the AI endpoint that routes each feature to a model configured on the server. |
| [`docs/`](docs/README.md) | Product, architecture and UI design notes, [running VoxBar Cloud](docs/OPERATIONS.md), [releasing](docs/RELEASING.md), and the [privacy policy](docs/legal/privacy.md) and [terms of service](docs/legal/terms.md). |

## How the pieces fit

```
┌──────────── app (device) ────────────┐        ┌──────── server (VoxBar Cloud) ─────────┐
│ audio → Silero VAD → ASR (Cohere /   │  text  │ /v1/auth/*      email sign-in, JWT     │
│ SenseVoice) → speakers (Sortformer / │ ─────▶ │ /v1/ai/chat     feature → plan → model │
│ Nemotron, WeSpeaker) → transcript    │        │ /v1/billing/*   Stripe Checkout/Portal │
│                                      │ ◀───── │ /v1/feedback    problem reports (FB-)  │
│ AI: VoxBar Cloud, your own key, or a │ answer │ /v1/telemetry   opt-in statistics      │
│ basic on-device summary (private)    │        │ /v1/status      notices, min version   │
└──────────────────────────────────────┘        │ /metrics        for operators          │
                                                │ usage: token counts only, no content   │
                                                └────────────────────────────────────────┘
                                                                 │
                                                                 ▼
                                                 OpenAI-compatible / Anthropic APIs
```

- **Audio stays on the device** unless the user picks a cloud speech-to-text service with their own key. Only the text an AI feature needs is sent, and never for notes marked private. Problem reports and usage statistics are sent only when the user chooses to, and never contain notes, transcripts or audio.
- **Three ways to get AI**: sign in to VoxBar Cloud (free plan: summaries, Ask AI, dictation polish, notes and knowledge; Pro adds Catch me up, Translate, Polish, briefs and skills), bring your own key (OpenAI, Azure OpenAI, Anthropic, Gemini, DeepSeek, Groq, OpenRouter), or turn on Private AI mode for a basic on-device summary with no cloud calls.
- **Models change on the server.** Which model serves which feature and plan lives in [`server/config/models.yaml`](server/config/models.yaml); the app only names the feature.

## Quick start

```bash
# App (Flutter SDK required)
cd app && flutter pub get && flutter run

# Server (Go 1.27, or Docker)
cd server && cp .env.example .env   # set VOXBAR_JWT_SECRET and a model API key
docker compose up --build            # API on http://localhost:8080
```

Point a development build at a local server by editing the VoxBar Cloud provider address under Settings › Speech & models › Advanced › AI Providers.

To build, test and contribute, see [CONTRIBUTING.md](CONTRIBUTING.md). CI (`.github/workflows/ci_and_release.yml`) tests every commit, builds the app for Android, Windows, macOS, Linux and iOS, and publishes a nightly pre-release from `main`. Stable releases, the server image and deployment are described in [docs/RELEASING.md](docs/RELEASING.md). Changes are in [CHANGELOG.md](CHANGELOG.md).

## License

Copyright © 2026 huangyingting. All rights reserved: see [LICENSE](LICENSE). VoxBar includes and downloads third-party components under their own licenses, listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
