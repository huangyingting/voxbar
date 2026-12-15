# VoxBar Privacy Policy

*Last updated: 15 December 2026* · [中文](privacy.zh-CN.md)

> **Draft.** Before VoxBar Cloud opens to the public, the operator's legal name, postal address, contact email and the countries where VoxBar Cloud runs are added here, and the text is reviewed by a lawyer for the markets VoxBar is offered in.

VoxBar is a meeting notes app. It records and transcribes on your device. Some features use **VoxBar Cloud**, our online service, or AI providers you connect yourself. This policy explains what leaves your device, what we keep, and the choices you have.

## In short

- Recordings, transcripts, notes, voiceprints and speech models stay on your device. We never receive your audio.
- When you use an AI feature through VoxBar Cloud, the text it needs is sent to a model provider to write the answer. We do not keep that text or the answer.
- For a VoxBar Cloud account we keep your email, a hash of your password, your plan and how many AI tokens you used each month.
- Problem reports and usage statistics are sent only when you choose. Neither contains notes, transcripts or audio.
- We do not sell your data, show ads, or train AI models on your content.

## 1. On your device

The app stores everything you create in its own folder on your device: recordings, transcripts, notes, documents, tasks, calendar data, people and companies, voiceprints (numbers that describe a voice, used to recognize speakers), settings and downloaded speech models. The database can be sealed with a key kept in your system's keystore, and backups can be encrypted with a password. Deleting the app or its data removes them. We cannot see or recover them.

Speech recognition, speaker separation, echo cancellation and noise reduction run on your device.

## 2. What leaves your device, and when

Only when you use a feature that needs it:

| When you… | What is sent | To whom |
| --- | --- | --- |
| Use an AI feature (summary, Ask AI, dictation polish, Catch me up, Translate, Polish, briefs, skills) with VoxBar Cloud | The text the feature needs (for example, the transcript of the note you are summarizing) | VoxBar Cloud, which forwards it to a model provider (see section 4) |
| Use an AI feature with your own API key | The same text | The provider you chose (OpenAI, Azure OpenAI, Anthropic, Google Gemini, DeepSeek, Groq, OpenRouter), under its own terms. It does not pass through VoxBar Cloud. |
| Choose a cloud speech-to-text service with your own key | Audio of the recording | That provider, under its own terms |
| Send notes to a destination (Notion, Slack, Teams, Telegram, a webhook, a folder…) | The notes you send | That destination |
| Sync a calendar | Your calendar token or feed address | Your calendar provider |
| Sync between devices over WebDAV or your local network | Your workspace, end-to-end encrypted with your password | Your WebDAV server or your other device; it cannot read the data |
| Download a speech model | A normal download request | Hugging Face, or the mirror you choose |
| Check for updates (on by default, can be turned off) | A request for the latest release | GitHub |
| Send a problem report | See section 6 | VoxBar Cloud |
| Turn on usage statistics | See section 7 | VoxBar Cloud |

Notes you mark **private**, and everything while **Private AI mode** is on, are never sent to any cloud AI.

Like any request on the internet, requests to Hugging Face and GitHub show them your IP address. VoxBar sends them nothing else about you.

## 3. Your VoxBar Cloud account

If you create an account we keep:

- your email address and a bcrypt hash of your password (never the password itself);
- your plan, when it renews or ends, and your Stripe customer ID if you upgraded;
- hashes of the sign-in tokens your devices hold (each lasts up to 30 days);
- for each month and feature, how many AI requests you made and how many tokens they used. This is how the monthly allowance works.

**Logs.** For each request our servers log the time, the route, your account ID, the app version, the feature, the model, token counts, timings and errors. Logs never contain your email, your IP address, the text you sent or the answer. They are kept for up to 30 days.

**Rate limits.** To slow down attacks, the server counts recent requests per IP address in memory for about a minute. IP addresses are not written to disk.

## 4. AI processing

VoxBar Cloud sends the text of an AI request to a model provider and returns the answer to your app. It does not store either. The providers we use process the text to produce the answer under their business API terms, which do not allow them to train their models on it. Some may keep requests for a limited time to detect abuse. The current providers are listed in the operator details above when VoxBar Cloud launches.

AI answers can be wrong. Check important details against the transcript.

## 5. Payments

Payments for VoxBar Pro are handled by Stripe. Your card details go to Stripe and never reach us. Stripe tells us your customer ID and whether your subscription is active. Stripe's privacy policy applies to the payment.

## 6. Problem reports

When you send a problem report (**Report a problem**), we receive:

- what you wrote;
- the email address you give for a reply, if you are signed out;
- if you leave it on, a diagnostic report: app version, device and operating system, settings, recent operations and errors, recent logs and the last crash record. It contains no notes, transcripts or audio, and you can see it before you send;
- your account ID, if you are signed in.

We use reports only to fix problems and answer you. They are kept for up to 180 days. Deleting your account deletes the reports you sent while signed in.

## 7. Usage statistics (opt-in)

Off unless you turn it on (Settings › Privacy). Once a week the app sends:

- a random install ID, which is not linked to your account and is replaced when you turn sharing off and on;
- the app version, platform, operating-system version, processor type, language and speech preset;
- counts such as recordings started, completed and failed, minutes recorded, imports, transcription results, crashes and stalls, how fast speech recognition ran, and which operations ran and how they ended.

**See what's sent** shows the exact content. Statistics are kept for up to 13 months and are only used in aggregate, to see whether VoxBar works well.

## 8. What we don't do

We don't sell or rent personal data. We don't show ads. We don't use your notes, transcripts, prompts or answers to train AI models, and we don't let our providers do so.

## 9. Your choices and rights

- **Delete your account** in the app (Settings › Speech & models › account). This deletes your account, its sign-in tokens, usage counts and the problem reports you sent while signed in. Stripe keeps payment records as the law requires.
- **Your content is on your device.** Export or back it up from the app, and delete it there.
- **Turn off** usage statistics and update checks at any time.
- You may ask what we hold about you, or ask us to correct or delete it, through the contact below. Depending on where you live (for example under the GDPR, the UK GDPR, the CCPA or China's PIPL), you may have further rights, including to complain to a data protection authority.

We process account data to provide the service you signed up for (contract), payment records to meet legal obligations, logs to keep the service secure (legitimate interest), and problem reports and statistics with your consent.

## 10. Security

Connections to VoxBar Cloud use TLS. Passwords are hashed with bcrypt. Sign-in tokens are stored hashed on the server and in your system's keystore on the device. Access to production systems is limited to the people who operate them.

## 11. Children

VoxBar is not directed at children under 16, and we do not knowingly create accounts for them.

## 12. Where data is processed

VoxBar Cloud runs in Microsoft Azure's Southeast Asia region (Singapore). It and its model providers may process data in countries other than yours. Where the law requires it, transfers are covered by appropriate safeguards such as standard contractual clauses.

## 13. Changes

We will post changes here and update the date above. For significant changes we will also tell you in the app.

## 14. Contact

Until the operator details are added, contact us through **Report a problem** in the app (Settings › Diagnostics) and leave an email address for the reply.
