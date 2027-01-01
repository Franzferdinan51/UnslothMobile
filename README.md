# Unsloth Studio Mobile

A native Flutter client (iOS + Android) for Unsloth Studio — talk to the Studio server running on your own machine over Tailscale, LAN or a tunnel. Built as real native widgets on Unsloth Studio's design language, not a WebView wrapper.

## Features

- **Pairing** — address + API key or password, or scan a pairing QR code (`unsloth://pair?url=…&key=…&name=…`). Saved servers reconnect automatically; keys are stored in the iOS Keychain / Android Keystore.
- **Chat** — streaming replies with reasoning blocks, markdown, code blocks, stop/regenerate, per-chat tool and sampling options. **Default system prompt** out of the box (persona + GenUI card contract) is sent with every chat; edit it in Chat tools, "Reset to default" restores it, and a custom prompt still gets the GenUI instructions appended if you leave them out. Working timer while a reply streams (the footer under a finished reply shows chars, ~tokens and tok/s — the composer stays clean; the message actions sheet repeats the speed: the engine's own rate from Studio's timings when the provider reports usage, else tokens over the round's actual generation time — measured per reply round, so tool calls and wait time never drag it down; external providers are asked to report usage via provider_request_usage), per-chat draft autosave, and replies survive the screen turning off (screen wakelock during a run + auto-continue on return). **Queue & steer** follow-ups: type while a reply streams to queue it (a queue bar above the composer lists waiting items with reorder, edit, remove, send-now) or flip the composer pill to Steer to stop the reply and send at once — queued items dispatch automatically one by one when a reply finishes. Message actions: copy, **edit & resend** (rewinds the chat and refills the composer), regenerate, delete (with confirm), and a jump-to-latest button when scrolled up. The chat list shows previews, message counts, pinned chats, offline search and swipe-archive.
- **Notifications & background runs** — a reply that finishes while the app is in the background posts a reply alert (chat title + a slice of the reply); tapping it opens that chat. Opt in or out and send a test alert from Settings → Notifications. On Android a silent ongoing "Generating reply…" notice shows while a background reply streams. Edits, regenerations and deletions sync back to the Studio copy (row pruning on delete).
- **Tools in chat** — web search, code execution, image generation, knowledge search and deep research toggle on by default; live tool cards show what ran (arguments, spinner → check, tap to expand the result) and the reply continues after the tool call.
- **GenUI cards (interactive)** — on by default; renders fenced `genui` blocks natively: stats, progress, bar/line/area/pie/**donut** **charts** (tap or drag a chart to read values; single or multi-series), **sortable** tables, lists, **tickable checklists** (state saved per chat), quiz questions with instant feedback, **flashcards** to flip, **polls** that send your choice back, **what-if sliders/calculators** with live formulas, **forms** that compose a prompt, **accordions**, **diffs**, image grids, swipeable **carousels**, activity **heatmaps**, agent **steps**, timelines, card grids (tappable when they carry a prompt or link), key-values, callouts, suggestion chips, tappable links, quotes, zoomable images, collapsible code with copy, and **tabs with nested sections**. Tolerant JSON (root arrays, `blocks` wrappers, single-block root, trailing commas, prose around JSON); a "Building a visual…" placeholder while a block is still streaming; malformed JSON degrades to a copyable error tile instead of throwing.
- **Create / Media studio** — Images and Video match Studio's tools with sub-categories: **Images** — Generate, Transform, Edit, Inpaint (paint a mask), Extend (grow the canvas), Reference, Train pointer; **Video** — Create, Animate (first/last frame), Reference, Continue a clip, Restyle (Cosmos3 Sim-Transfer when set up on the host), Train pointer; plus galleries with in-app video player and Translate with streaming.
- **Audio** — Studio's Audio page in full: Speech (TTS), Voices (preview, save from a clip, delete), Music (prompt + lyrics + instrumental, length, takes), Sounds (SFX), Change voice, Edit words, Clean & split (trim/fade/effect/background + stem separation), Transcribe, and a Train pointer; shared now-playing bar with pause/resume, seek and stop.
- **Models** — local models (load/unload, GGUF variants) and external providers, model picker sheet.
- **Train & Export** — five tabs: **Live** (loss / LR / grad-norm charts, GPU hardware telemetry, model-load progress, warnings, stop-and-save and reset-state), **History** (all runs across pages, search + status filters, full loss/LR curves, resume from checkpoint, re-use config and jump to export), **New run** (LoRA/QLoRA/full fine-tuning, continued pretraining and GRPO/DPO/ORPO/KTO RL objectives, dataset upload from the phone, Hugging Face datasets, token preview with trained-token highlighting and full advanced optimizer/LoRA settings), **Image LoRA** (diffusion LoRA families with defaults, image dataset upload + curated example import, thumbnail previews and run history) and **Export** (checkpoint browser, GGUF quant picker, 16-bit merged safetensors or LoRA adapter, live export logs and cancel).
- **Monitor** — host system metrics.
- **Settings** — Studio's real colour palettes (29), thinking/reasoning options, advanced settings.
- **Polish** — chat Allow/Deny cards for paused tools, working Stop (cancels the run server-side), new chats start on your last-used model, active-only chat counts.
- Works over loopback via `adb reverse`, LAN, Tailscale or any tunnel URL.

## Platforms & branches

- `main` — iOS: Liquid Glass surfaces (blurred translucent cards, bubbles, floating tab bar and composer over a soft ambient backdrop) with glossy controls.
- `android` — Android: Studio's flat palette with light gloss, bubbly radii and lifted primary buttons.

## Requirements

- Flutter 3.47+ (Dart 3)
- A reachable Unsloth Studio server (`http://<host>:8888`)
- An API key from Studio → Settings → API keys

## Build

```bash
flutter pub get

# Android
flutter build apk --debug          # or --release with your own signing config

# iOS (set your own team / bundle id in ios/Runner.xcodeproj first)
flutter build ios --release
```

`android/app/build.gradle*` and `ios/Runner.xcodeproj/project.pbxproj` ship with the author's bundle id / team — change them to yours before building.

## Test

```bash
flutter test
```

## Project layout

```
lib/
  core/      api_client.dart, app_state.dart, chat_options.dart, models.dart
  theme/     app_theme.dart (Studio palettes + Hellix font)
  ui/        home_shell, chat_page, chat_thread_page, models_page, train_page,
             create_page (+ images/video/audio/translate), system_page, settings_*,
             explore_page, pairing_page, chat_tools_sheet
  widgets/   common.dart, genui.dart
```

## Credits

- **Unsloth / Unsloth Studio** — this client is built for [Unsloth Studio](https://github.com/unslothai/unsloth) ([unsloth.ai](https://unsloth.ai), [docs.unsloth.ai](https://docs.unsloth.ai)). Its REST/OpenAI-compatible API, design language, colour palettes, Unsloth logo and Hellix typeface come from the Unsloth Studio project. Thanks to the Unsloth team for making fast local training and a local-first studio available.
- **Flutter & packages** — `provider`, `http`, `shared_preferences`, `flutter_secure_storage`, `mobile_scanner`, `flutter_markdown`, `url_launcher`, `video_player`, `audioplayers`, `file_picker`, `wakelock_plus`, `flutter_local_notifications`, `cupertino_icons`.
- **GenUI schema ideas** — the `genui` block contract extends ideas from Nous Research's Hermes GenUI blocks and the CopilotKit Standard Catalog (flashcards, polls, sliders, forms, carousels, image grids, heatmaps, accordions).

See [CREDITS.md](CREDITS.md) for the full attribution notice.

## Notes

- Cleartext HTTP is allowed on both platforms so a plain `http://…:8888` server works on a trusted network. Use a tunnel or TLS for anything public.
- No credentials or tokens are stored in this repository.
- Not affiliated with or endorsed by Unsloth AI; "Unsloth", "Unsloth Studio" and the Unsloth logo are trademarks of their owners.
