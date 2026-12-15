# Adaptive notes, outputs and context memory

> **Status:** implemented (issue #3, closed). The capture track's phone checks (90-minute endurance, pocket recording, Bluetooth headsets) continue in #4.

## Summary

Make VoxBar fit its most common uses (work meetings, formal minutes, sales calls online and in person, classes and training, hiring, user research, cross-language meetings) without making users pick a "meeting type". The design:

1. **Adaptive notes.** One notes format whose sections come from what was said and from what the user jotted down, plus parts every meeting needs.
2. **Outputs.** What differs by scenario is the thing you deliver afterwards: follow-up email, CRM update, formal minutes, flashcards, scorecard. These become outputs, suggested at the top of the notes and learned from use.
3. **Context memory.** Meetings link to what they are about (a customer, a course, a project, a hiring role, a study). Each of those gets a timeline, open items, a scoped Ask AI, summaries across its meetings, and a brief before the next meeting.

Phases 1 and 2 ship together. A parallel track makes capture and transcription hold up in these scenarios.

---

## Background: the scenarios

| Scenario | Who | Fit today | Main gaps |
|---|---|---|---|
| Team meetings, 1:1s, standups | Everyone at work | Good: call detection, notes, tasks, series, calendar | Most notes are written with the **Call** template by mistake (see "Bug" below) |
| Formal minutes (company, board, government) | Admins, PMs, secretaries | Partial | No formal layout (time, place, attendees, agenda, resolutions, owners and deadlines); no Word export |
| Sales: video calls and field visits (insurance, real estate, advisers, pharma reps) | Sales | Partial | Thin sales notes (no budget, timeline, decision process or competitors); no CRM-ready output; no per-customer history; pocket recording on a phone is untested |
| Classes and training | Students, trainees | Weak | Classes get "Decisions" and "Action items"; no study outputs (concepts, definitions, flashcards, practice questions, exam review); 60–90 min phone recordings are untested |
| Hiring interviews | Recruiters, hiring managers | Partial | One "Interview" template mixes hiring and customer discovery; no scorecard; no comparison across candidates |
| User research and expert calls | PMs, researchers, investors | Partial | No verbatim-quote output; no synthesis across interviews |
| Cross-language meetings | International teams | Fair: live translation (Pro); transcription defaults to the system language plus English | Bilingual notes and exports |
| Creators and journalists | Podcasters, reporters | Fair: transcript, SRT/VTT | Chapters with timestamps, quotes, repurposed posts |
| Medical, legal | Doctors, lawyers | Not targeted | Professional formats and compliance. Later. |

### Bug: the default template doesn't exist
`WorkspaceSettings.defaultTemplateId` defaults to `tpl-general` (`lib/models/domain_models.dart`), and calendar notes use `general` (`calendar_controller.dart`). Neither exists, so `MeetingsController.templateById` falls back to the first template, **Call**. Most notes today get Call sections (Overview, Key Takeaways, Action Items, Follow-ups).

---

## Discussion: the options considered

1. **Pick a template (today).** Users rarely pick one before a meeting, and fixed sections leave empty headings or misfile content.
2. **Scenario packs:** each scenario is a bundle of a notes format, actions and detection cues, picked automatically after recording. Rejected because:
   - **Real meetings are mixed.** A sales call turns into product feedback; a class ends in Q&A. Fixed sections still misfit.
   - **Misclassification is visible.** Fixing it means learning our taxonomy.
   - **The value is in what you do after the meeting, not in the notes layout.**
3. **Chosen: adaptive notes, outputs, context memory.**
   - Scenario knowledge stays internal (prompts, ranking) and is never a choice the user must make.
   - A user needs only three ideas: record, read, act.
   - It handles mixed meetings.
   - It grows in value with use, because of the memory.
   - A new scenario means adding an output, not a new structure.

Cost: teams that want identical fields every time (for example, sales operations) take one extra step and pin a format to a folder or a recurring meeting.

## Principles
- **Nothing to choose before recording.** One record button everywhere.
- **Differences show up after the meeting.** They are outputs, not layouts.
- **Suggest, don't ask.** Learn from what the user does, and offer automation once a habit is clear.
- **Never move or create things silently.** Auto-links are suggestions until confirmed, or until they come from an unambiguous source (a calendar series already linked to the folder).
- **Private AI mode keeps working.** Everything has an on-device fallback, simpler but useful.
- **One home per job.** Reuse folders, people and companies, skills, automations, calendar prep and Ask AI; don't add parallel modules.

---

## Design

### 1. Adaptive notes

**The structure comes from the content.**
- The notes prompt (`AiRouterService._draftMeetingNotes`) stops asking for template sections. It asks for:
  - **overview**
  - **sections:** titled by the topics actually discussed, in order. When the user wrote notes during the meeting (`liveNotes`), their points become the skeleton and are filled out. This weaving already exists.
  - **key facts** *(new):* numbers, amounts, dates, deadlines, names, places, each with its timestamp.
  - **decisions**, **action items** (owner, due date), **open questions**. These stay as they are. In a class, homework is an action item and decisions are simply empty.
  - **suggested outputs** *(new):* 2–3 output ids from the catalog (section 2), with a one-line reason each.
  - **subject** *(new):* what the meeting is about (organisation, course, project…), as a name and a kind (section 3).
- All of this comes from **the same single LLM call**; there is no extra request.

**Pinned formats replace templates.**
- `SessionTemplate` and `CustomTemplate` become **optional formats** that can be pinned to a folder or a calendar series. `CalendarSeries.defaultTemplateId` already exists; add a format to folders.
- Pinned notes use the fixed sections, as today. Otherwise notes are adaptive.
- The per-note "Template" pill becomes "Format: Adaptive ▾", where a fixed format can still be chosen.

**Bug fix:** remove the dangling `tpl-general` and `general` ids. The default is adaptive.

**On-device fallback** (Private AI mode, model unavailable):
- Keep the current extractive notes.
- Add key facts by pattern: amounts, dates, percentages, deadlines.
- Suggest outputs by keyword cues.

**Model:** `SessionSummary` gains `keyFacts` (text plus a seconds offset) and `suggestedOutputs` (skill id plus reason), both kept in the JSON summary column. `templateName` becomes `format` (empty means adaptive).

### 2. Outputs

Outputs are the existing **meeting skills** (`SkillScope.meeting`, `AutomationController.runMeetingSkillToNote`). Outputs across a folder are the existing **workspace skills** (`runWorkspaceSkill(projectId:)`).

**New and revised built-in outputs:**

| Output | For | Notes |
|---|---|---|
| Follow-up email *(exists)* | Calls, sales, external meetings | Uses recipient names and the commitments made |
| **Formal minutes** | Formal meetings | Time, place, attendees, agenda, discussion per item, resolutions, owners and deadlines. Exportable to **.docx** |
| **CRM update** | Sales | Fixed fields: account, contacts and roles, need, budget, timeline, decision process, competitors, objections, stage, next step and date. Copy-ready; a key/value form for later integrations |
| **Study notes** | Classes, training | Concepts, definitions, examples and formulas, what to review |
| **Flashcards** | Classes | Q/A pairs. Copy as Markdown, or CSV for Anki |
| **Practice quiz** | Classes | Questions with answers and explanations |
| **Interview scorecard** | Hiring | Competencies with evidence (quotes and timestamps), concerns, recommendation |
| **Quotes & insights** | User research, journalism | Verbatim quotes with timestamps and speakers; insights |
| **Chapters** | Long talks, podcasts | Timestamped chapters |
| Executive recap, Risks & gaps, Requirements, Communication coach *(exist)* | — | Unchanged |

**Suggestions:**
- The notes show an **"Next" strip** with 2–3 suggested outputs: the AI's picks, re-ranked by this user's usage.
- One tap creates the document. The existing skill menu stays for everything else.

**Learning:**
- Record, locally, which outputs a user runs, by format and subject kind.
- When the same output has been run after three or more similar meetings, offer to automate it: "Draft a follow-up email after every customer call?" This creates an `AutomationRule` with a new **condition** (subject kind, or folder).

**Export:**
- Add **.docx**, a minimal OOXML writer using the bundled `archive` package. Use it for formal minutes, and as a general export option for notes and documents.
- PDF is printing the HTML export; it can come later.

### 3. Context memory: subjects

**What a subject is:** a **folder with a kind**: `general` (today's folders), `customer`, `course`, `project`, `hiring` (a role), or `research` (a study). Notes already have `projectId` and folder filters, and briefs can already be limited to a folder, so subjects reuse all of that.
- A `customer` subject links to an `OrganizationRecord` and its `ContactRecord`s, which already exist in Memory.
- A `hiring` subject's notes each concern a candidate (a contact).

**Automatic linking, most to least certain:**
1. A calendar series with `CalendarSeries.defaultProjectId` (exists): linked silently.
2. Attendee email domains matching an organisation linked to a customer subject: linked silently, shown with "Linked to ACME · Change".
3. The notes' `subject` (from the AI) or keyword cues matching an existing subject by name: a **suggestion chip**, "Add to ACME?".
4. No match: a suggestion to **create** one, "New customer: ACME?", with the kind pre-filled.

**Subject page** (the folder view, extended by kind):
- **Where things stand:** a short state that refreshes after each new note (one cached LLM call; extractive fallback on device).
- **Timeline:** the meetings and documents, each with its overview.
- **Open items:** the subject's tasks and open questions (existing items, filtered).
- **People:** for customer and hiring subjects.
- **Ask about this subject:** a chat scoped to the subject's notes (existing `ChatThread` attachments).
- **Outputs across meetings**, by kind:
  - customer: customer history, deal status
  - course: exam review, glossary
  - project: status update (exists)
  - hiring: candidate comparison
  - research: research synthesis (themes with supporting quotes)

**Before the next meeting:**
- Calendar prep exists (`CalendarController.generateMeetingPrepForEvent`, `MeetingPrepRecord`). It gains the subject's history:
  - the last meeting's overview
  - open items, with those owned by the other side highlighted
  - key facts (budget, dates)
  - questions still unanswered
- It shows on the "Coming up" card, in the reminder notification, and on the live note when recording starts.

**Privacy:** linking uses only local data (calendar, contacts, notes). Private notes never go into a cloud summary or a cloud subject summary.

### 4. Parallel track: capture and transcription for these scenarios

| Need | Work |
|---|---|
| 90-min class on a phone | Endurance test on the emulator and a device: battery, memory, recording continuity, notes for long transcripts (condensation exists) |
| Pocket and field recording | Foreground-service robustness, screen-off capture, Bluetooth headset changes; a quick start from the lock screen and widget (exists) |
| Noisy rooms | VAD threshold presets by environment; check SenseVoice and Cohere in noise |
| Chinese–English code-switching | The multi-language setting exists; add a code-switching fixture to the real-speech CI test |
| In-person multi-speaker | Diarization on mic-only recordings; quick naming of speakers from attendees |

---

## What changes, by area

**Data and migration (schema v10)**
- `Project`: add `kind`, `organizationId`, `pinnedFormatId`, and a `stateSummary` cache.
- `SessionSummary` JSON: add `keyFacts`, `suggestedOutputs`, `subject`; `templateName` becomes `format`.
- `AutomationRule`: add `condition` (subject kind or folder).
- New `output_usage` table (skill id, format, subject kind, timestamp).
- Migrate the dangling default template ids to adaptive. Keep custom templates as pinnable formats.

**AI** (`ai_router_service.dart`)
- New notes prompt and parser (adaptive sections, key facts, suggestions, subject), with JSON shape tests and on-device fallbacks.
- New skill prompts for the outputs above, with Chinese section names when the notes are Chinese.
- A subject state summary, refreshed incrementally from the previous state plus the new note.
- Prep briefs with subject history.

**Controllers**
- `MeetingsController`: adaptive by default, pinned formats, applying subject links.
- `AutomationController`: output usage, automation offers, conditional rules.
- `CalendarController`: subject-aware prep.
- A new `SubjectsController` for linking and suggestions, or part of `MeetingsController`.

**UI**
- Note view: the "Next" strip; a key facts block; a subject chip; "Format: Adaptive ▾".
- Folder view becomes the subject page, by kind.
- Folder creation asks for its kind (default general).
- The prep card and the live-note header show the brief.
- Desktop and phone layouts (phone: the strip scrolls horizontally; the subject page is a native list).

**Export:** a `.docx` writer and formal minutes in it.

**Localization:** every new string through `tx()`; the translation test already enforces this.

**Tests**
- Prompt and parser tests with fake models.
- On-device fallbacks.
- Linking rules (series, domain, suggestion).
- Migration v9 → v10.
- `.docx` validity: unzip and check the XML.
- Large-text phone layouts for the new views.
- Real-speech CI extended with a code-switching fixture.

## Capabilities needed

- An LLM that returns structured JSON reliably: VoxBar Cloud models and BYOK providers. This already holds for the notes call; its shape grows.
- On-device heuristics for key facts and suggestions (regex and keywords, English and Chinese).
- Calendar attendee emails, from sync: Google, Outlook, CalDAV, ICS.
- OOXML (.docx) generation in pure Dart.
- No new native code for phases 1–2. The capture track may touch the Android foreground service.

## Feature checklist (phases 1 and 2)

- [x] Fix the dangling default template ids; adaptive notes by default
- [x] Adaptive notes prompt with key facts, suggested outputs and subject; on-device fallbacks
- [x] Pinned formats for folders and calendar series (the existing templates)
- [x] New outputs: formal minutes, CRM update, study notes, flashcards (Markdown and Anki CSV), practice quiz, interview scorecard, quotes & insights, chapters
- [x] "Next" strip on notes; output usage learning; offers to automate; conditional automation rules
- [x] `.docx` export (formal minutes and general)
- [x] Subjects: folder kinds, organisation link, automatic linking (series, domain, suggestion), create suggestions
- [x] Subject page: state, timeline, open items, people, scoped Ask, cross-meeting outputs by kind
- [x] Subject-aware pre-meeting brief (card, notification, live note)
- [ ] Capture track: noise reduction, code-switching fixture and in-person speaker naming done; 90-min phone endurance and pocket recording need real phones (#4)
- [x] Schema v10 migration and tests; translations; large-text layouts

## Later
- Integrations: Feishu, DingTalk and WeCom; HubSpot, Salesforce and Slack (CRM update fields map to these).
- PDF export.
- Bilingual notes.
- Professional outputs (medical SOAP, legal) once compliance is decided.

## Risks and open questions
- **Wrong auto-links.** Only series and domain matches link silently; everything else is a suggestion.
- **Adaptive sections vary between meetings.** Teams that need consistency pin a format; CRM update and formal minutes have fixed fields.
- **Prompt size and cost.** The notes reply grows a little; subject summaries are one extra call per new note in a subject, and can be turned off.
- **Private AI mode** gets simpler fallbacks. Check that they stay useful.
- The partial "auto template" experiment from the discussion (`git stash` on `main`) is superseded by this design. Keep only the default-template fix from it.
