# Media Studio audit — Images, Video, Audio, Translate, Create, Library

Date: 2027-01-01. Host: this Mac, Unsloth Studio at `http://127.0.0.1:8888`.
All live probes were read-only GETs. No generation endpoint was called.

## Generation request schemas — verified, no body fixes needed

Checked against the live OpenAPI (with `$ref` resolution) and the Studio web
frontend JS (`images-B8Mv1zcX.js`, `video-oF8hLIkk.js`):

- `POST /api/inference/images/generate` — `workflow` enum, `init_image`,
  `mask_image`, `source_image`, `reference_images`, `strength`, `upscale`,
  `width`/`height`, `steps`, `guidance`, `seed`, `negative_prompt`. The app's
  generate/transform/edit/inpaint/upscale bodies already match.
- `POST /api/inference/video/generate` — `prompt`, `negative_prompt`,
  `duration_s`, `aspect_ratio`, `first_frame`, `last_frame`,
  `reference_images`, `continuation_video`, `continued_from`,
  `continuation_keep`. The app's animate/reference/continue bodies already
  match (duration is sent as an int via `.round()`; schema type is number).
- `POST /api/inference/audio/run` — `workflow` ∈ clone/speak/edit/convert/
  music/separate; `mode` ∈ song/sfx/edit; nested `inputs` (exactly one of
  `input_id`/`clip_id`/`voice_id`), `convert` (mode speech/singing, pitch
  −24..24, style source/target), `edit` (action repaint/extend/cover/
  continue/inpaint/restyle, `ranges` ≤ 8, `strength` 0..1). The app's
  music/sfx/convert/edit/separate bodies already match.
- `POST /api/inference/audio/speech` — `input`, `voice`, `response_format`,
  `speed`, `language`. Matches.
- `POST /api/inference/video/restyle` — matches.
- `POST /api/inference/audio/process` — start/end/fade/effect/amount/
  background/background_level. Matches.

## Live GET statuses checked

200 OK: `/api/inference/images/status`, `/api/inference/video/status`,
`/api/library` (items carry `favorite` bool, `media.prompt`, `audio.durationS`
/ `model`, `contentType`, `fileUrl`), `/api/library/favorites` (`{ids: [...]}`),
`/api/inference/audio/catalog`, `/api/inference/audio/formats`,
`/api/inference/audio/voices`, `/api/inference/audio/stt/status`,
`/api/inference/images/gallery`, `/api/inference/video/gallery`,
`/api/inference/audio/gallery`, `/api/inference/images/generate-progress`,
`/api/inference/video/generate-progress`.

404 on this host (not wired): `/api/inference/audio/status`,
`/api/library/folders` (GET only; POST exists). `/api/inference/audio/model-options`
returned 422 without a query param — not used by the app.

## Bugs fixed

- Audio page: `AudioPlayer` stream subscriptions (`onPlayerStateChanged`,
  `onPositionChanged`, `onDurationChanged`, `onPlayerComplete`) were never
  stored or cancelled — leaked on dispose. Now stored in `_playerSubs` and
  cancelled in `dispose()`.
- `audio_format.dart`: `audioMimeForExt('opus')` returned `audio/ogg`;
  now returns `audio/opus`. Magic-byte sniffing required ≥ 12 bytes, so
  short `OggS`/`fLaC`/`ftyp`/`ID3` headers fell through to the `mp3`
  default — each signature now only requires its own length.
- Library detail: `context.read<AppState>().api!` could crash when
  disconnected — now guarded.
- Audio `_load` swallowed every failure silently (empty voice list, no
  feedback). First failure is now surfaced as an `ErrorBox` with Retry.
- Audio error cards (`_errorCard`) had no retry — speech, clean and
  transcribe errors now retry their action.

## Features added

- `lib/core/api_ext_media.dart` (new): `MediaApiExt` on `StudioApi` —
  `patchLibraryItem` (favorite/name/folder), `libraryFavorites`,
  `libraryPeaks`, `markLibraryOpened`, `libraryDownloadBytes`; plus
  top-level `libraryKindOf` (contentType → image/video/audio/model/other).
- `lib/ui/media_save.dart` (new): `saveMediaBytes` / `saveMediaBytesDirect`
  using `FilePicker.saveFile` (v13 signature verified in the pub cache),
  falling back to a temp-directory write with a snackbar showing the full
  path and a Copy action.
- Library page: kind filter chips (All/Images/Videos/Audio/Other) and a
  Favorites filter; search now also matches `media.prompt` and `audio.model`;
  star button in the detail sheet (optimistic, rollback on error, PATCH
  `favorite`); in-app Preview sheet (images via the stream endpoint with
  auth header; audio/video fetched with the auth header into a temp file
  and played locally — external browsers can't send the Authorization
  header); Save file button in the detail sheet.
- Save file buttons: image preview sheet, video preview sheet, audio
  speech result, audio gallery rows. Latest image result is now tappable
  to open its preview.

## Verified, no change needed

- Polling loops in images/video/audio generation are guarded by a
  generation id + `mounted` checks, so they exit when the page is left or
  the job finishes (no `Timer.periodic` leaks).
- Video preview sheet disposes its `VideoPlayerController` after the sheet
  closes; audio `_playBytes`/`_playUrl` write temp files with a concrete
  extension (iOS `AVPlayer` requires one) via `audioExtFor`.
- All `Image.network` calls in owned pages pass `api.mediaHeaders` and
  have `errorBuilder` placeholders (library cards, image preview, video
  frame pickers, audio gallery thumbnails).
- Translate page: stream subscription is cancelled by `await for` break on
  unmount; model-load errors degrade to a "Pick a model" card.

## Needs shared-file changes (not done — other agents own these)

None required for the above. `lib/core/api_client.dart` already exposes
`get/post/put/patch/delete`, `fetchBytes`, `mediaUrl`, `mediaHeaders`,
`token`, `baseUrl` — all new calls live in `lib/core/api_ext_media.dart`.

## Tests

`test/media_audit_test.dart` — pure-logic tests for `audioExtFor`
(fmt/mime/magic-bytes/short-buffer fallback), `audioMimeForExt`, and
`libraryKindOf`. No network. Run with
`flutter test test/media_audit_test.dart test/audio_format_test.dart`.
