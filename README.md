# VoxBar

AI meeting notes for Windows, macOS, Linux, Android and iOS. Speech recognition runs on the device; summaries, questions and the other AI features run on **VoxBar Cloud** (or on your own API key).

| Directory | What it is |
| --- | --- |
| [`app/`](app/README.md) | The Flutter app: recording, on-device speech models (ASR, VAD, speaker separation), notes, tasks, calendar, knowledge. |
| [`server/`](server/README.md) | VoxBar Cloud, a Go service: accounts (email + password), plans and monthly AI allowances, Stripe billing, and the AI endpoint that routes each feature to a model configured on the server. |
| `docs/` | Product, architecture and UI design notes, and [running VoxBar Cloud](docs/OPERATIONS.md). |

## How the pieces fit

```
┌──────────── app (device) ────────────┐        ┌──────── server (VoxBar Cloud) ─────────┐
│ audio → Silero VAD → ASR (Cohere /   │  text  │ /v1/auth/*      email sign-in, JWT     │
│ SenseVoice) → speakers (Sortformer / │ ─────▶ │ /v1/ai/chat     feature → plan → model │
│ Nemotron, WeSpeaker) → transcript    │        │ /v1/billing/*   Stripe Checkout/Portal │
│                                      │ ◀───── │ usage: token counts only, no content   │
│ AI: VoxBar Cloud, your own key, or a │ answer └────────────────────────────────────────┘
│ basic on-device summary (private)    │                         │
└──────────────────────────────────────┘                         ▼
                                                 OpenAI-compatible / Anthropic APIs
```

- **Audio never leaves the device.** Only the text an AI feature needs is sent, and never for notes marked private.
- **Three ways to get AI**: sign in to VoxBar Cloud (free plan: summaries, Ask AI, dictation polish, notes and knowledge; Pro adds Catch me up, Translate, Polish, briefs and skills), bring your own key (OpenAI, Azure OpenAI, Anthropic, Gemini, DeepSeek, Groq, OpenRouter), or turn on Private AI mode for a basic on-device summary with no cloud calls.
- **Models change on the server.** Which model serves which feature and plan lives in [`server/config/models.yaml`](server/config/models.yaml); the app only names the feature.

## Quick start

```bash
# App (Flutter SDK required)
cd app && flutter pub get && flutter run

# Server (Go 1.26, or Docker)
cd server && cp .env.example .env   # set VOXBAR_JWT_SECRET and a model API key
docker compose up --build            # API on http://localhost:8080
```

Point a development build at a local server by editing the VoxBar Cloud provider address under Settings › Speech & models › Advanced › AI Providers.

CI (`.github/workflows/ci_and_release.yml`) analyzes and tests both, builds the app for Android, Windows, macOS, Linux and iOS, and publishes releases.
