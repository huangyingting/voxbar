# App design lessons

What building VoxBar's app taught us about threads, state, settings and the phone: the problems users felt (a frozen window, a dialog that wouldn't close, a recording that stopped), what caused them, and the rules we keep now. Rendering performance is in [PERFORMANCE_LESSONS.md](PERFORMANCE_LESSONS.md), native code, tests and CI in [ENGINEERING_LESSONS.md](ENGINEERING_LESSONS.md), the speech pipeline in [SPEECH_LESSONS.md](SPEECH_LESSONS.md). The rules for components and tokens are in [UI_DESIGN_SPEC.md](UI_DESIGN_SPEC.md).

## 1. The UI thread only draws

**A frozen UI was a design problem, not a bug.** The window hung and a download dialog wouldn't close. Four causes added up:

- One state object of over ten thousand lines, with more than 200 places that told the whole UI to rebuild, observed at the top of the app: any change rebuilt everything, the theme included.
- High-frequency data went through the same notification: download progress about 8 times a second, the clock, playback, every streamed AI token.
- Downloads ran on the UI isolate: network, disk, a whole archive read into memory to extract it, then the file read again for its checksum.
- Recognition took every core: the live captions decoded a growing segment again every 1.4 s on 4 threads, and the final segments queued behind them.

**What we do now.**

- Every model call runs on a long-lived worker isolate per engine family (`NativeEngineWorker`), with priorities: model release first, then final segments, then speculative work, which is refused when the worker is busy.
- The audio pipeline (speech detection, echo, noise) has its own isolate; the UI isolate only forwards frames to it and receives segments and levels ([SPEECH_PIPELINE.md](SPEECH_PIPELINE.md)).
- Downloads run on their own isolate: the SHA-256 is computed while downloading, archives are extracted as a stream, and every stage can be cancelled. Closing the dialog never stops the download; the settings show its progress.
- High-frequency values (download bytes, the clock, meters, captions, playback) are `ValueNotifier`s that repaint only the widget showing them. Streamed AI text notifies at most every 80 ms.
- Startup work that isn't needed for the first frame (engine probes, the device check, update checks) waits until the app is idle (`runStartupTask`), and the hardware measurement is cached for 30 days.

**On phones the UI thread is the platform's main thread.** Since Flutter 3.29 the Dart UI isolate runs on the Android and iOS main thread. Audio posted to it every 100 ms shares that thread with drawing, and an unbounded queue of audio messages grows while the UI is busy. Keep the hot path's work off it and the messages it receives small.

**The component that owns a recording must outlive the screen.** On Android, capture belonged to the activity, and its `onDestroy` stopped it: swiping the app away from recent apps, or the system reclaiming the activity, ended the recording. Capture now belongs to the foreground service. On every platform, ask what happens to a recording when the window goes away.

## 2. State

**One composition root, controllers per area, and views that select.** `AppState` creates the services and owns a controller per area (`lib/state/controllers/`). A view listens to the part it shows, not to the whole state. Opening a 1,500-turn meeting used to cost 2.2 s per unrelated change, because the note page rebuilt every turn on every notification; with views that select what they show and lists that build only visible rows, it is about 2 ms.

**Load what is shown, not what exists.** With 300 hour-long meetings (120,000 turns), startup read every transcript into memory: 128 MB more and 0.73 s. Now only the newest few load; others load when opened into a cache capped at about 20,000 turns, with the open and the recording meeting pinned. Search and the cross-meeting AI features read SQLite directly instead of caching. Transcripts render a window of 150 turns.

**Write once per event, not once per update.** Each new turn used to rewrite the meeting's full-text index from all its turns, and each turn copied its text into the meeting's timeline (a second copy of the transcript, also read at startup). The index is rebuilt once when the recording stops, and the timeline keeps at most one beat a minute.

**Free what is idle.** Local models are unloaded after 5 minutes without use (the speech model is kept while recording) and reload on demand.

## 3. Fail where the user can see it

**"Ready" must mean the thing that will run is ready.** The app showed speech recognition as ready when any speech model was downloaded, while the selected one wasn't, so recordings silently fell back to placeholder text. Readiness now checks the selected model, and downloading a model selects it when the selected one is missing.

**Silent fallbacks hide broken builds.** Local Windows builds didn't include the speech engine DLL, and nothing said so. Native errors came back as an empty result. The shims now report what failed (`voxbar_last_error()`, shown in diagnostics), the build warns when the libraries are missing, and CI requires every native test to run.

**A feature without an entry point is dead code with tests.** About 25 working, tested functions were reachable only from tests, and the app saved a crash-recovery checkpoint every 15 s that it never offered back. Either connect a feature to the UI or remove it; the recovery prompt now exists.

**Run the real app on the real platform.** Screenshot tests passed while the Android app didn't start (Android's SQLite has no FTS5; the app now bundles its own), every normal stop showed "recording interrupted" (a timing problem in stopping), the Android quick-settings tile did nothing (its command wasn't handled), and the iOS shortcut's source file wasn't in the Xcode project. One session on an emulator found all four.

## 4. Simple by default

**Presets first, knobs under Advanced.** The model settings asked users to pick a recognizer, a diarizer and runtimes. Now one choice, *how VoxBar runs on this device* (Light, Balanced, Best quality), downloads and switches everything, with a recommendation from the device's memory and the meeting language. Individual models, providers and memory settings sit under a folded *Advanced*. The features that help everyone are on by default.

**One home per job.** A review found the same job in two to four places, with separate data: four ways to act when a meeting ends (automation rules, export rules, notification channels, connectors), four kinds of custom prompts, three chat interfaces over one chat engine, two lists both called notes, three trash bins. They became one model each: destinations and rules, AI skills with a target, one chat component. Before adding a setting or a screen, look for the place that already does the job.

**Keep heavy, low-quality work off the device.** A local 2–4B language model wrote noticeably worse notes than a cloud model, downloaded 1.3–5.7 GB, and competed with transcription for CPU and memory. The app keeps speech on the device; notes and other AI features come from VoxBar Cloud or the user's own API key, and the app works offline without them.

## 5. A phone is not a small desktop

**Different jobs.** In a meeting the phone is in a pocket or on the table: it can remind you and start recording in one tap, but it can't record a call it isn't making (the phone app holds the microphone, and recording calls is blocked), and listening in the background all day is limited and drains the battery. So phones get meeting reminders from the calendar (scheduled with the system, working while the app is closed) and one-tap starts (notification actions, a quick-settings tile, a home-screen widget, Siri and Shortcuts). Call detection and the complex editors (skills, automations, templates) stay on computers; phones can use them, not edit them.

**Native behaviour.** Pages push and pop with the platform's gestures and back button; dialogs are bottom sheets that avoid the keyboard; menus and confirmations use the platform's own sheets and alerts; switches, segmented controls and tab bars are the system's; touch targets are finger-sized. Desktop-only settings (tray, global hotkeys, start at login, the local MCP server) are hidden on phones.

## 6. Detect the event, not the app

**A meeting app running isn't a meeting.** Detection first looked for meeting apps in the process list, and since they live in the tray all day, the prompt was almost always on. A call is when a meeting app uses the microphone (it opens it only in a call, and keeps it while muted) or plays audio (covering a muted listener). A browser playing audio counts only when the calendar has a meeting with a link right now; chat apps count only with the microphone. It must hold over repeated checks (two for the microphone, three for audio) before the prompt, so a voice message doesn't trigger it.

**Then make the next step one tap.** The prompt is a system notification (the user is looking at the meeting app, not VoxBar), names the calendar meeting when there is one, records the microphone and the system audio, and the recording stops by itself about a minute after the call ends. Dismissing it applies to this call only.

## Checklist for an app change

- Does any of it run on the UI isolate: FFI, file or network I/O, parsing, DSP? Move it to a worker.
- Does a value change more than once a second? Give it a `ValueNotifier` and a widget of its own.
- Does a view rebuild for data it doesn't show?
- What happens to a recording if the window or activity goes away?
- Does memory grow with the number of meetings, or with what is open?
- If it fails, where does the user see it?
- Is there already a place that does this job? Does it need a setting, or a good default?
- On a phone: is it the phone's job, and does it behave like the platform?
- Run it in the real app, on each platform it changes.
