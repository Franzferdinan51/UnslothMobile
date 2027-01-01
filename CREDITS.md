# Credits & attribution

Unsloth Studio Mobile is a community-built native client for **Unsloth Studio**.
It is not an official Unsloth product and is not endorsed by Unsloth AI.

## Unsloth / Unsloth Studio

- [Unsloth on GitHub](https://github.com/unslothai/unsloth) — Unsloth's open-source
  fine-tuning library and the Unsloth Studio server this app talks to.
- [unsloth.ai](https://unsloth.ai) — the project home page.
- [docs.unsloth.ai](https://docs.unsloth.ai) — documentation for Unsloth and Studio.

What this app borrows from the Unsloth Studio project:

- The Studio REST / OpenAI-compatible API surface (chat, tools, models, training,
  export, hub, knowledge, audio, images, video, system monitor).
- The Studio design language: colour palettes, card radii, status pills, and the
  Unsloth Studio mark used for the app icon and splash.
- The Hellix typeface shipped inside Studio's frontend assets.

"Unsloth", "Unsloth Studio", the Unsloth logo and the Hellix name/typeface belong to
their respective owners. They are credited here with thanks to the Unsloth team for
making fast local training and a local-first studio available to everyone.

## Flutter and Dart packages

This app is built with Flutter and these open-source packages (via pub.dev, under
their respective licenses):

| Package | Purpose | License |
|---|---|---|
| `flutter` / `flutter_test` | App framework | BSD-3-Clause |
| `provider` | State management | MIT |
| `http` | REST + streaming client | BSD-3-Clause |
| `shared_preferences` | Local settings, drafts, GenUI state | BSD-3-Clause |
| `flutter_secure_storage` | Keychain / Keystore server credentials | BSD-3-Clause |
| `mobile_scanner` | Pairing QR scanner | MIT |
| `flutter_markdown` | Markdown rendering in chat | BSD-3-Clause |
| `url_launcher` | External links | BSD-3-Clause |
| `video_player` | Video playback (Video studio, gallery) | BSD-3-Clause |
| `audioplayers` | Audio playback (Audio studio) | MIT |
| `file_picker` | Picking local media / datasets | MIT |
| `wakelock_plus` | Keep the screen awake during replies | BSD-3-Clause |
| `cupertino_icons` | Icons | MIT |

## GenUI schema inspiration

The fenced `genui` JSON contract used by the chat renderer extends ideas from:

- [Nous Research Hermes Agent](https://github.com/NousResearch/hermes-agent) GenUI
  blocks (stats, progress, checklists, tabs, sliders, calculators, forms, heatmaps).
- [CopilotKit Standard Catalog](https://docs.copilotkit.ai) (flashcards, polls,
  sliders, forms, carousels, image grids, follow-up suggestions).
- [lm-mini-chat](https://github.com/Franzferdinan51/lm-mini-chat) — the earlier
  Flutter GenUI experiments this renderer grew out of.

All GenUI rendering in this app is implemented natively in Flutter — no HTML or
WebView is used.
