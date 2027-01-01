# Unsloth Studio Mobile

A native Flutter client (iOS + Android) for Unsloth Studio — talk to the Studio server running on your own machine over Tailscale, LAN or a tunnel. Built as real native widgets on Unsloth Studio's design language, not a WebView wrapper.

## Features

- **Pairing** — address + API key or password, or scan a pairing QR code (`unsloth://pair?url=…&key=…&name=…`). Saved servers reconnect automatically; keys are stored in the iOS Keychain / Android Keystore.
- **Chat** — streaming replies with reasoning blocks, markdown, code blocks, stop/regenerate, per-chat tool and sampling options. **Default system prompt** out of the box (persona + GenUI card contract) is sent with every chat; edit it in Chat tools, "Reset to default" restores it, and a custom prompt still gets the GenUI instructions appended if you leave them out. Working timer while a reply streams, per-chat draft autosave, and replies survive the screen turning off (screen wakelock during a run + auto-continue on return).
- **Tools in chat** — web search, code execution, image generation, knowledge search and deep research toggle on by default; live tool cards show what ran (arguments, spinner → check, tap to expand the result) and the reply continues after the tool call.
- **GenUI cards** — on by default; renders fenced `genui` blocks natively: stats, progress, bar/line/area **charts** (single or multi-series), tables (horizontal scroll), lists, checklists, agent **steps**, timelines, card grids, key-values, callouts, chips, tappable links, quotes, images, code with copy, and **tabs with nested sections**. Tolerant JSON (root arrays, `blocks` wrappers, single-block root, trailing commas, prose around JSON); a "Building a visual…" placeholder while a block is still streaming; malformed JSON degrades to a copyable error tile instead of throwing.
- **Create / Media studio** — Images and Video match Studio's tools with sub-categories: **Images** — Generate, Transform, Edit, Inpaint (paint a mask), Extend (grow the canvas), Reference, Train pointer; **Video** — Create, Animate (first/last frame), Reference, Continue a clip, Restyle (Cosmos3 Sim-Transfer when set up on the host), Train pointer; plus galleries with in-app video player and Translate with streaming.
- **Audio** — Studio's Audio page in full: Speech (TTS), Voices (preview, save from a clip, delete), Music (prompt + lyrics + instrumental, length, takes), Sounds (SFX), Change voice, Edit words, Clean & split (trim/fade/effect/background + stem separation), Transcribe, and a Train pointer; shared now-playing bar with pause/resume, seek and stop.
- **Models** — local models (load/unload, GGUF variants) and external providers, model picker sheet.
- **Train** — datasets and training runs.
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

## Notes

- Cleartext HTTP is allowed on both platforms so a plain `http://…:8888` server works on a trusted network. Use a tunnel or TLS for anything public.
- No credentials or tokens are stored in this repository.
