/// Pure prompt-library model and helpers for the Create (image/video/audio)
/// studio. No Flutter or package imports — everything here is plain Dart so it
/// can be unit-tested and reused from any UI layer.
library;

import 'dart:convert';
import 'dart:math';

/// A curated style chip that appends a reusable fragment to a prompt.
class CreateStyleTag {
  const CreateStyleTag({
    required this.id,
    required this.label,
    required this.promptFragment,
    required this.category,
  });

  final String id;
  final String label;
  final String promptFragment;
  final String category;
}

const List<CreateStyleTag> kCreateStyleTags = <CreateStyleTag>[
  // Style
  CreateStyleTag(
    id: 'photorealistic',
    label: 'Photorealistic',
    promptFragment: 'photorealistic, ultra-detailed, natural skin texture',
    category: 'Style',
  ),
  CreateStyleTag(
    id: 'cinematic-35mm',
    label: 'Cinematic 35mm',
    promptFragment: 'cinematic 35mm film still, anamorphic framing',
    category: 'Style',
  ),
  CreateStyleTag(
    id: 'anime',
    label: 'Anime',
    promptFragment: 'anime illustration, clean lineart, cel shading',
    category: 'Style',
  ),
  CreateStyleTag(
    id: 'watercolor',
    label: 'Watercolor',
    promptFragment: 'watercolor painting, soft pigment bleed, paper grain',
    category: 'Style',
  ),
  CreateStyleTag(
    id: 'oil-painting',
    label: 'Oil painting',
    promptFragment: 'oil painting, visible brushstrokes, rich impasto',
    category: 'Style',
  ),
  CreateStyleTag(
    id: 'pixel-art',
    label: 'Pixel art',
    promptFragment: 'pixel art, crisp 16-bit sprite detail',
    category: 'Style',
  ),
  CreateStyleTag(
    id: 'cyberpunk-neon',
    label: 'Cyberpunk neon',
    promptFragment: 'cyberpunk neon, holographic signage, wet reflective streets',
    category: 'Style',
  ),
  CreateStyleTag(
    id: 'minimalist-vector',
    label: 'Minimalist vector',
    promptFragment: 'minimalist vector illustration, flat shapes, clean edges',
    category: 'Style',
  ),
  CreateStyleTag(
    id: 'isometric-3d',
    label: 'Isometric 3D',
    promptFragment: 'isometric 3D render, orthographic projection, soft global illumination',
    category: 'Style',
  ),
  CreateStyleTag(
    id: 'concept-art',
    label: 'Concept art',
    promptFragment: 'concept art, painterly environment design, grand scale',
    category: 'Style',
  ),
  CreateStyleTag(
    id: 'ink-sketch',
    label: 'Ink sketch',
    promptFragment: 'ink sketch, cross-hatching, expressive linework',
    category: 'Style',
  ),
  // Lighting
  CreateStyleTag(
    id: 'golden-hour',
    label: 'Golden hour',
    promptFragment: 'golden hour light, warm low sun, long shadows',
    category: 'Lighting',
  ),
  CreateStyleTag(
    id: 'studio-softbox',
    label: 'Studio softbox',
    promptFragment: 'studio softbox lighting, even key light, gentle falloff',
    category: 'Lighting',
  ),
  CreateStyleTag(
    id: 'neon-rim-light',
    label: 'Neon rim light',
    promptFragment: 'neon rim light, colored edge highlights',
    category: 'Lighting',
  ),
  CreateStyleTag(
    id: 'volumetric-light',
    label: 'Volumetric light',
    promptFragment: 'volumetric light, visible god rays, atmospheric haze',
    category: 'Lighting',
  ),
  CreateStyleTag(
    id: 'candlelit-ambience',
    label: 'Candlelit ambience',
    promptFragment: 'candlelit ambience, warm flicker glow, intimate shadows',
    category: 'Lighting',
  ),
  // Camera & Detail
  CreateStyleTag(
    id: 'soft-depth-of-field',
    label: 'Soft depth of field',
    promptFragment: 'soft depth of field, creamy bokeh background',
    category: 'Camera & Detail',
  ),
  CreateStyleTag(
    id: 'ultra-detailed-macro',
    label: 'Ultra-detailed macro',
    promptFragment: 'ultra-detailed macro, razor-sharp micro texture',
    category: 'Camera & Detail',
  ),
  CreateStyleTag(
    id: 'film-grain',
    label: 'Film grain',
    promptFragment: 'subtle film grain, organic analog texture',
    category: 'Camera & Detail',
  ),
  CreateStyleTag(
    id: 'telephoto-compression',
    label: 'Telephoto compression',
    promptFragment: 'telephoto compression, 135mm lens, flat background planes',
    category: 'Camera & Detail',
  ),
  CreateStyleTag(
    id: 'wide-angle',
    label: 'Wide-angle perspective',
    promptFragment: 'wide-angle perspective, dramatic converging lines',
    category: 'Camera & Detail',
  ),
  // Mood
  CreateStyleTag(
    id: 'dark-fantasy',
    label: 'Dark fantasy',
    promptFragment: 'dark fantasy, gothic ornamentation, ominous atmosphere',
    category: 'Mood',
  ),
  CreateStyleTag(
    id: 'moody-chiaroscuro',
    label: 'Moody chiaroscuro',
    promptFragment: 'moody chiaroscuro, deep shadows, single dramatic key',
    category: 'Mood',
  ),
  CreateStyleTag(
    id: 'dreamlike',
    label: 'Dreamlike',
    promptFragment: 'dreamlike atmosphere, ethereal haze, pastel glow',
    category: 'Mood',
  ),
  CreateStyleTag(
    id: 'serene-calm',
    label: 'Serene calm',
    promptFragment: 'serene calm mood, quiet composition, soft pastels',
    category: 'Mood',
  ),
];

/// Unique style-tag categories in catalog order.
List<String> createStyleCategories() {
  final out = <String>[];
  for (final tag in kCreateStyleTags) {
    if (!out.contains(tag.category)) out.add(tag.category);
  }
  return List<String>.unmodifiable(out);
}

/// Case-insensitive check whether [prompt] already carries [tag]'s fragment.
bool promptHasStyleTag(String prompt, CreateStyleTag tag) {
  if (prompt.isEmpty || tag.promptFragment.isEmpty) return false;
  return prompt.toLowerCase().contains(tag.promptFragment.toLowerCase());
}

String _trimPromptEdges(String prompt) {
  var out = prompt;
  while (true) {
    final next = out.trim();
    if (next.endsWith(',')) {
      out = next.substring(0, next.length - 1);
      continue;
    }
    if (next == out) return next;
    out = next;
  }
}

String _normalizePromptCommas(String prompt) {
  final parts = <String>[];
  for (final raw in prompt.split(',')) {
    final part = raw.trim();
    if (part.isNotEmpty) parts.add(part);
  }
  return parts.join(', ');
}

/// Adds [tag]'s fragment when [enabled] (never duplicating it) or removes it
/// when disabled, tidying leftover commas and spacing without touching
/// unrelated prompt words.
String applyStyleTagToPrompt(String prompt, CreateStyleTag tag, bool enabled) {
  final fragment = tag.promptFragment.trim();
  final base = _trimPromptEdges(prompt);
  if (fragment.isEmpty) return base;
  if (enabled) {
    if (promptHasStyleTag(base, tag)) return base;
    return base.isEmpty ? fragment : '$base, $fragment';
  }
  if (!promptHasStyleTag(base, tag)) return base;
  final pattern = RegExp(RegExp.escape(fragment), caseSensitive: false);
  final stripped = base.replaceAll(pattern, '');
  return _normalizePromptCommas(stripped);
}

/// A ready-to-use, curated image generation idea.
class CreatePromptIdea {
  const CreatePromptIdea({
    required this.id,
    required this.title,
    required this.prompt,
    required this.category,
    required this.width,
    required this.height,
    required this.steps,
    required this.guidance,
    required this.tag,
  });

  final String id;
  final String title;
  final String prompt;
  final String category;
  final int width;
  final int height;
  final int steps;
  final double guidance;
  final String tag;
}

const List<CreatePromptIdea> kCreatePromptIdeas = <CreatePromptIdea>[
  // Portrait
  CreatePromptIdea(
    id: 'portrait-window-light',
    title: 'Weathered fisherman in window light',
    prompt: 'Close-up portrait of an older fisherman with weathered skin, soft window light, '
        'shallow depth of field, 85mm lens, natural skin texture',
    category: 'Portrait',
    width: 896,
    height: 1152,
    steps: 28,
    guidance: 5.5,
    tag: '👤',
  ),
  CreatePromptIdea(
    id: 'portrait-neon-rain',
    title: 'Silver-haired portrait in neon rain',
    prompt: 'Young woman with silver hair standing in neon rain, reflections on wet glass, '
        'cinematic teal and magenta glow',
    category: 'Portrait',
    width: 896,
    height: 1152,
    steps: 26,
    guidance: 5.0,
    tag: '🌧️',
  ),
  CreatePromptIdea(
    id: 'portrait-studio-editorial',
    title: 'Editorial dancer on crimson',
    prompt: 'Editorial studio portrait of a dancer mid-motion, seamless crimson backdrop, '
        'sculpted single softbox, crisp fashion detail',
    category: 'Portrait',
    width: 1024,
    height: 1024,
    steps: 24,
    guidance: 4.5,
    tag: '💃',
  ),
  // Landscape
  CreatePromptIdea(
    id: 'landscape-alpine-dawn',
    title: 'Alpine valley at dawn',
    prompt: 'Misty alpine valley at dawn, layered mountain ridges, pink light spilling over '
        'snowfields, crisp air',
    category: 'Landscape',
    width: 1216,
    height: 832,
    steps: 26,
    guidance: 5.0,
    tag: '🏔️',
  ),
  CreatePromptIdea(
    id: 'landscape-desert-storm',
    title: 'Desert canyon thunderstorm',
    prompt: 'Vast desert canyon under a rolling thunderstorm, lightning on the horizon, '
        'warm sandstone walls, dramatic clouds',
    category: 'Landscape',
    width: 1344,
    height: 768,
    steps: 28,
    guidance: 5.5,
    tag: '🌩️',
  ),
  CreatePromptIdea(
    id: 'landscape-tropical-cove',
    title: 'Hidden tropical cove',
    prompt: 'Hidden tropical cove with turquoise water, limestone cliffs, dappled morning sun '
        'on palm leaves, clear lagoon',
    category: 'Landscape',
    width: 1216,
    height: 832,
    steps: 22,
    guidance: 4.5,
    tag: '🏝️',
  ),
  // Anime
  CreatePromptIdea(
    id: 'anime-rooftop-dusk',
    title: 'School rooftop at dusk',
    prompt: 'Anime girl on a school rooftop at dusk, cherry blossom petals drifting, warm '
        'gradient sky, clean lineart, cel shading',
    category: 'Anime',
    width: 896,
    height: 1152,
    steps: 24,
    guidance: 5.0,
    tag: '🌸',
  ),
  CreatePromptIdea(
    id: 'anime-rain-street',
    title: 'Rainy city street slice-of-life',
    prompt: 'Anime city street in the rain, glowing vending machines, reflections in puddles, '
        'slice-of-life mood, detailed background art',
    category: 'Anime',
    width: 1216,
    height: 832,
    steps: 24,
    guidance: 5.0,
    tag: '🍥',
  ),
  CreatePromptIdea(
    id: 'anime-mecha-hangar',
    title: 'Mecha kneeling in a hangar',
    prompt: 'Anime mecha kneeling in a dim hangar, sparks falling, dramatic backlight, '
        'cel shading, mechanical panel detail',
    category: 'Anime',
    width: 1024,
    height: 1024,
    steps: 28,
    guidance: 5.5,
    tag: '🤖',
  ),
  // Product
  CreatePromptIdea(
    id: 'product-perfume',
    title: 'Luxury perfume on stone',
    prompt: 'Luxury glass perfume bottle on a stone pedestal, floating water droplets, dark '
        'gradient backdrop, studio rim light, commercial photography',
    category: 'Product',
    width: 1024,
    height: 1024,
    steps: 30,
    guidance: 5.5,
    tag: '🧴',
  ),
  CreatePromptIdea(
    id: 'product-sneaker',
    title: 'Floating sneaker hero shot',
    prompt: 'Sneaker floating above a concrete platform with swirling dust, hard light and '
        'crisp shadow, bold color pop',
    category: 'Product',
    width: 1024,
    height: 1024,
    steps: 26,
    guidance: 5.0,
    tag: '👟',
  ),
  CreatePromptIdea(
    id: 'product-camera-flatlay',
    title: 'Vintage camera flat lay',
    prompt: 'Vintage film camera flat lay on oak wood, leather strap, brass accents, warm '
        'morning light, tidy composition',
    category: 'Product',
    width: 1216,
    height: 832,
    steps: 20,
    guidance: 4.5,
    tag: '📷',
  ),
  // Architecture
  CreatePromptIdea(
    id: 'architecture-brutalist',
    title: 'Brutalist library at dusk',
    prompt: 'Brutalist concrete library at dusk, geometric shadows, lone figure walking, '
        'minimal composition, misty blue hour',
    category: 'Architecture',
    width: 1152,
    height: 896,
    steps: 24,
    guidance: 4.5,
    tag: '🏛️',
  ),
  CreatePromptIdea(
    id: 'architecture-kyoto-alley',
    title: 'Kyoto alley in evening rain',
    prompt: 'Narrow Kyoto alley with wooden machiya houses, paper lanterns glowing in '
        'evening rain, wet stone pavement',
    category: 'Architecture',
    width: 832,
    height: 1216,
    steps: 26,
    guidance: 5.0,
    tag: '🏮',
  ),
  CreatePromptIdea(
    id: 'architecture-futuristic-bridge',
    title: 'Parametric bridge in fog',
    prompt: 'Futuristic pedestrian bridge wrapped in parametric steel ribbons, fog below, '
        'dawn sky, calm architectural elegance',
    category: 'Architecture',
    width: 1344,
    height: 768,
    steps: 24,
    guidance: 5.0,
    tag: '🌉',
  ),
  // Fantasy
  CreatePromptIdea(
    id: 'fantasy-floating-isles',
    title: 'Floating islands with waterfalls',
    prompt: 'Floating islands with waterfalls spilling into clouds, ancient stone arches, '
        'epic scale, painterly fantasy concept art',
    category: 'Fantasy',
    width: 1344,
    height: 768,
    steps: 28,
    guidance: 6.0,
    tag: '🏰',
  ),
  CreatePromptIdea(
    id: 'fantasy-forest-spirit',
    title: 'Antlered forest spirit',
    prompt: 'Forest spirit crowned with antlers and moss, bioluminescent mushrooms, shafts '
        'of moonlight through ancient trees',
    category: 'Fantasy',
    width: 896,
    height: 1152,
    steps: 28,
    guidance: 6.0,
    tag: '🍄',
  ),
  CreatePromptIdea(
    id: 'fantasy-dragon-peak',
    title: 'Dragon coiled around a peak',
    prompt: 'Enormous dragon coiled around a snowy mountain peak, tiny monastery below, '
        'storm clouds parting with golden light',
    category: 'Fantasy',
    width: 1216,
    height: 832,
    steps: 28,
    guidance: 6.5,
    tag: '🐉',
  ),
  // Cyberpunk
  CreatePromptIdea(
    id: 'cyberpunk-market',
    title: 'Neon night market',
    prompt: 'Cyberpunk night market in a neon-drenched alley, holographic signs, street food '
        'steam, crowds in rain jackets',
    category: 'Cyberpunk',
    width: 1216,
    height: 832,
    steps: 28,
    guidance: 5.5,
    tag: '🌃',
  ),
  CreatePromptIdea(
    id: 'cyberpunk-samurai',
    title: 'Cybernetic samurai rooftop',
    prompt: 'Cybernetic samurai with a glowing katana, rain-slick rooftop, megacity skyline '
        'behind, magenta and cyan rim light',
    category: 'Cyberpunk',
    width: 896,
    height: 1152,
    steps: 28,
    guidance: 5.5,
    tag: '⚔️',
  ),
  CreatePromptIdea(
    id: 'cyberpunk-hover-bike',
    title: 'Hover bike at a desert motel',
    prompt: 'Hover bike parked under a flickering motel sign, desert highway, retro-futurist '
        'skyline on the horizon',
    category: 'Cyberpunk',
    width: 1344,
    height: 768,
    steps: 26,
    guidance: 5.0,
    tag: '🏍️',
  ),
  // Food
  CreatePromptIdea(
    id: 'food-ramen-still-life',
    title: 'Steaming tonkotsu ramen',
    prompt: 'Steaming bowl of tonkotsu ramen, soft egg, chashu, chopsticks lifting noodles, '
        'moody overhead light, food photography',
    category: 'Food',
    width: 1024,
    height: 1024,
    steps: 26,
    guidance: 5.0,
    tag: '🍜',
  ),
  CreatePromptIdea(
    id: 'food-berry-tart',
    title: 'Rustic berry tart',
    prompt: 'Rustic berry tart on a marble counter, powdered sugar falling, bright natural '
        'side light, flaky golden crust',
    category: 'Food',
    width: 1024,
    height: 1024,
    steps: 24,
    guidance: 4.5,
    tag: '🥧',
  ),
  CreatePromptIdea(
    id: 'food-espresso-pour',
    title: 'Espresso mid-pour',
    prompt: 'Espresso pouring into a ceramic cup, crema swirl captured mid-pour, dark café '
        'background, warm highlight',
    category: 'Food',
    width: 896,
    height: 1152,
    steps: 22,
    guidance: 4.5,
    tag: '☕',
  ),
  // 3D Art
  CreatePromptIdea(
    id: '3d-plush-robot',
    title: 'Felt and metal toy robot',
    prompt: 'Cute toy-like robot made of soft felt and brushed metal, studio floor, clay '
        'render, soft global illumination',
    category: '3D Art',
    width: 1024,
    height: 1024,
    steps: 24,
    guidance: 4.5,
    tag: '🧸',
  ),
  CreatePromptIdea(
    id: '3d-glass-whale',
    title: 'Glass whale over pastel city',
    prompt: 'Translucent glass whale swimming through a city of pastel blocks, caustics, '
        'soft global illumination, stylized 3D render',
    category: '3D Art',
    width: 1216,
    height: 832,
    steps: 26,
    guidance: 5.0,
    tag: '🐋',
  ),
  CreatePromptIdea(
    id: '3d-isometric-loft',
    title: 'Isometric artist loft',
    prompt: 'Isometric cozy artist loft, tiny potted plants, skylight beams, pastel palette, '
        'clean 3D miniature diorama',
    category: '3D Art',
    width: 1024,
    height: 1024,
    steps: 24,
    guidance: 4.5,
    tag: '🏠',
  ),
  // Wildlife
  CreatePromptIdea(
    id: 'wildlife-snow-leopard',
    title: 'Snow leopard on a ridge',
    prompt: 'Snow leopard padding across a rocky ridge, cold morning light, breath visible '
        'in the air, wildlife photography',
    category: 'Wildlife',
    width: 1216,
    height: 832,
    steps: 28,
    guidance: 5.0,
    tag: '🐆',
  ),
  CreatePromptIdea(
    id: 'wildlife-hummingbird',
    title: 'Hummingbird at a scarlet flower',
    prompt: 'Hummingbird hovering at a scarlet flower, wings frozen mid-beat, emerald bokeh, '
        'high-speed macro wildlife shot',
    category: 'Wildlife',
    width: 1152,
    height: 896,
    steps: 28,
    guidance: 5.0,
    tag: '🐦',
  ),
  CreatePromptIdea(
    id: 'wildlife-elephant-dust',
    title: 'Elephant herd at sunset',
    prompt: 'Elephant herd crossing a dusty plain at sunset, golden backlight, long shadows, '
        'documentary wildlife framing',
    category: 'Wildlife',
    width: 1344,
    height: 768,
    steps: 26,
    guidance: 5.0,
    tag: '🐘',
  ),
];

/// Unique idea categories in catalog order.
List<String> createPromptIdeaCategories() {
  final out = <String>[];
  for (final idea in kCreatePromptIdeas) {
    if (!out.contains(idea.category)) out.add(idea.category);
  }
  return List<String>.unmodifiable(out);
}

/// Filters ideas by a case-insensitive [query] over title/prompt/category and
/// an optional [category] (`'All'` or empty means every category).
List<CreatePromptIdea> filterCreatePromptIdeas({
  String query = '',
  String category = 'All',
}) {
  final q = query.trim().toLowerCase();
  final cat = category.trim().toLowerCase();
  final allCats = cat.isEmpty || cat == 'all';
  final out = <CreatePromptIdea>[];
  for (final idea in kCreatePromptIdeas) {
    if (!allCats && idea.category.toLowerCase() != cat) continue;
    if (q.isNotEmpty) {
      final haystack =
          '${idea.title}\n${idea.prompt}\n${idea.category}'.toLowerCase();
      if (!haystack.contains(q)) continue;
    }
    out.add(idea);
  }
  return List<CreatePromptIdea>.unmodifiable(out);
}

/// Picks a random idea from [kCreatePromptIdeas].
CreatePromptIdea randomCreatePromptIdea({Random? random}) {
  final rng = random ?? Random();
  return kCreatePromptIdeas[rng.nextInt(kCreatePromptIdeas.length)];
}

/// A user-saved prompt (`kind` is one of `'image'`, `'video'`, `'audio'`,
/// `'translate'`).
class SavedPromptItem {
  const SavedPromptItem({
    required this.id,
    required this.title,
    required this.text,
    required this.kind,
    required this.createdAtMs,
  });

  static const List<String> kKinds = <String>[
    'image',
    'video',
    'audio',
    'translate',
  ];

  final String id;
  final String title;
  final String text;
  final String kind;
  final int createdAtMs;

  SavedPromptItem copyWith({
    String? id,
    String? title,
    String? text,
    String? kind,
    int? createdAtMs,
  }) {
    return SavedPromptItem(
      id: id ?? this.id,
      title: title ?? this.title,
      text: text ?? this.text,
      kind: kind ?? this.kind,
      createdAtMs: createdAtMs ?? this.createdAtMs,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'text': text,
        'kind': kind,
        'createdAtMs': createdAtMs,
      };

  /// Tolerant decoder: returns null for malformed entries instead of throwing.
  static SavedPromptItem? fromJson(Map<String, dynamic> m) {
    final rawId = m['id'];
    final rawText = m['text'];
    if (rawId is! String || rawId.trim().isEmpty) return null;
    if (rawText is! String || rawText.trim().isEmpty) return null;
    final rawTitle = m['title'];
    final title = rawTitle is String && rawTitle.trim().isNotEmpty
        ? rawTitle.trim()
        : _fallbackTitle(rawText.trim());
    final rawKind = m['kind'];
    final kind = rawKind is String && kKinds.contains(rawKind.trim().toLowerCase())
        ? rawKind.trim().toLowerCase()
        : 'image';
    final rawCreated = m['createdAtMs'];
    final createdAtMs = rawCreated is int
        ? rawCreated
        : rawCreated is num
            ? rawCreated.toInt()
            : 0;
    return SavedPromptItem(
      id: rawId.trim(),
      title: title,
      text: rawText,
      kind: kind,
      createdAtMs: createdAtMs,
    );
  }
}

String _fallbackTitle(String text) {
  final trimmed = text.trim();
  if (trimmed.length <= 32) return trimmed;
  return trimmed.substring(0, 32).trim();
}

/// Records [prompt] at the front of [history], trimming, ignoring prompts
/// shorter than 3 chars, deduping case-insensitively, and capping at [limit].
List<String> recordPromptInHistory(
  List<String> history,
  String prompt, {
  int limit = 30,
}) {
  final cap = limit < 0 ? 0 : limit;
  final trimmed = prompt.trim();
  if (trimmed.length < 3 || cap == 0) {
    return List<String>.unmodifiable(history.take(cap));
  }
  final lower = trimmed.toLowerCase();
  final out = <String>[trimmed];
  for (final entry in history) {
    if (out.length >= cap) break;
    if (entry.trim().toLowerCase() == lower) continue;
    out.add(entry);
  }
  return List<String>.unmodifiable(out);
}

String _savedPromptKey(SavedPromptItem item) =>
    '${item.kind.trim().toLowerCase()}\u0000${item.text.trim().toLowerCase()}';

/// Inserts [item] at the front of [items], replacing any item with the same
/// `id` and dropping exact `kind+text` duplicates (case-insensitive), capped
/// at [limit].
List<SavedPromptItem> upsertSavedPromptInList(
  List<SavedPromptItem> items,
  SavedPromptItem item, {
  int limit = 100,
}) {
  final cap = limit < 0 ? 0 : limit;
  if (cap == 0) return const <SavedPromptItem>[];
  final out = <SavedPromptItem>[item];
  final seen = <String>{_savedPromptKey(item)};
  for (final existing in items) {
    if (out.length >= cap) break;
    if (existing.id == item.id) continue;
    if (!seen.add(_savedPromptKey(existing))) continue;
    out.add(existing);
  }
  return List<SavedPromptItem>.unmodifiable(out);
}

/// Decodes a stored JSON list of saved prompts. Malformed JSON, non-list
/// payloads, and bad elements are tolerated and yield `[]` / skipped entries.
List<SavedPromptItem> decodeSavedPromptList(String? rawJson) {
  if (rawJson == null || rawJson.trim().isEmpty) {
    return const <SavedPromptItem>[];
  }
  Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } catch (_) {
    return const <SavedPromptItem>[];
  }
  if (decoded is! List) return const <SavedPromptItem>[];
  final out = <SavedPromptItem>[];
  for (final element in decoded) {
    if (element is! Map) continue;
    try {
      final item = SavedPromptItem.fromJson(
        Map<String, dynamic>.from(element),
      );
      if (item != null) out.add(item);
    } catch (_) {
      // Skip malformed elements.
    }
  }
  return List<SavedPromptItem>.unmodifiable(out);
}

/// Encodes [items] as a JSON list string.
String encodeSavedPromptList(List<SavedPromptItem> items) =>
    jsonEncode(<Map<String, dynamic>>[
      for (final item in items) item.toJson(),
    ]);
