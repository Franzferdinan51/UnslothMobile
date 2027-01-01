import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/create_prompt_library.dart';
import 'package:unsloth_studio/services/create_prompt_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ---------------------------------------------------------------------------
  // Style tag library
  // ---------------------------------------------------------------------------

  group('style tags', () {
    test('catalog has 20+ tags across the four curated categories', () {
      expect(kCreateStyleTags.length, greaterThanOrEqualTo(20));
      final ids = kCreateStyleTags.map((t) => t.id).toSet();
      expect(ids.length, kCreateStyleTags.length, reason: 'ids must be unique');

      final categories = createStyleCategories();
      expect(categories, isNotEmpty);
      expect(categories.toSet().length, categories.length,
          reason: 'categories must be unique and ordered');
      expect(
        categories,
        containsAll(<String>['Style', 'Lighting', 'Camera & Detail', 'Mood']),
      );
      for (final tag in kCreateStyleTags) {
        expect(tag.label.trim(), isNotEmpty);
        expect(tag.promptFragment.trim(), isNotEmpty);
        expect(tag.category.trim(), isNotEmpty);
      }
    });

    test('promptHasStyleTag matches case-insensitively', () {
      final tag = kCreateStyleTags
          .firstWhere((t) => t.id == 'photorealistic');
      expect(promptHasStyleTag('A portrait', tag), isFalse);
      expect(
        promptHasStyleTag(
          'A portrait, PHOTOREALISTIC, ultra-detailed, natural skin texture',
          tag,
        ),
        isTrue,
      );
      expect(promptHasStyleTag('', tag), isFalse);
    });

    test('applyStyleTagToPrompt appends to empty prompt cleanly', () {
      final tag =
          kCreateStyleTags.firstWhere((t) => t.id == 'golden-hour');
      expect(applyStyleTagToPrompt('', tag, true), tag.promptFragment);
      expect(applyStyleTagToPrompt('   ', tag, true), tag.promptFragment);
      expect(applyStyleTagToPrompt(', ,', tag, true), tag.promptFragment);
    });

    test('applyStyleTagToPrompt trims trailing commas before appending', () {
      final tag = kCreateStyleTags.firstWhere((t) => t.id == 'film-grain');
      expect(
        applyStyleTagToPrompt('lighthouse at night, ', tag, true),
        'lighthouse at night, ${tag.promptFragment}',
      );
      expect(
        applyStyleTagToPrompt('lighthouse at night,,,', tag, true),
        'lighthouse at night, ${tag.promptFragment}',
      );
    });

    test('applyStyleTagToPrompt is idempotent and case-insensitive', () {
      final tag = kCreateStyleTags.firstWhere((t) => t.id == 'anime');
      final once = applyStyleTagToPrompt('A girl in a field', tag, true);
      final twice = applyStyleTagToPrompt(once, tag, true);
      expect(twice, once);
      expect(
        twice.toLowerCase().split(tag.promptFragment.toLowerCase()).length - 1,
        1,
        reason: 'fragment must appear exactly once',
      );

      final upper = 'A girl, ${tag.promptFragment.toUpperCase()}';
      expect(applyStyleTagToPrompt(upper, tag, true), upper.trim());
      expect(promptHasStyleTag(upper, tag), isTrue);
    });

    test('applyStyleTagToPrompt removes fragment and tidies commas', () {
      final tag = kCreateStyleTags.firstWhere((t) => t.id == 'golden-hour');
      final withTag = applyStyleTagToPrompt('sailboat on a lake', tag, true);
      expect(withTag, 'sailboat on a lake, ${tag.promptFragment}');

      expect(applyStyleTagToPrompt(withTag, tag, false), 'sailboat on a lake');

      // Fragment in the middle leaves a clean separator.
      expect(
        applyStyleTagToPrompt(
          'sailboat, ${tag.promptFragment}, at sunset',
          tag,
          false,
        ),
        'sailboat, at sunset',
      );

      // Uppercase fragment removal is case-insensitive.
      expect(
        applyStyleTagToPrompt(
          'sailboat, ${tag.promptFragment.toUpperCase()}',
          tag,
          false,
        ),
        'sailboat',
      );
    });

    test('applyStyleTagToPrompt never touches unrelated prompt words', () {
      final tag = kCreateStyleTags.firstWhere((t) => t.id == 'anime');
      // Only the full fragment is removed; free-standing "anime" is preserved.
      final prompt =
          'anime poster of a fox, ${tag.promptFragment}, flat colors';
      expect(
        applyStyleTagToPrompt(prompt, tag, false),
        'anime poster of a fox, flat colors',
      );

      // Removing a tag that is not present leaves the prompt intact (trimmed).
      final other = kCreateStyleTags.firstWhere((t) => t.id == 'pixel-art');
      expect(
        applyStyleTagToPrompt('a quiet harbor,  ', other, false),
        'a quiet harbor',
      );

      // Partial fragment text is not removed.
      expect(
        applyStyleTagToPrompt(
          'anime illustration in a book',
          tag,
          false,
        ),
        'anime illustration in a book',
      );
    });

    test('applyStyleTagToPrompt collapses messy spacing when disabling', () {
      final tag = kCreateStyleTags.firstWhere((t) => t.id == 'film-grain');
      final messy = 'a ,  b ,  ${tag.promptFragment} ,   c';
      expect(applyStyleTagToPrompt(messy, tag, false), 'a, b, c');
    });
  });

  // ---------------------------------------------------------------------------
  // Prompt ideas catalog
  // ---------------------------------------------------------------------------

  group('prompt ideas', () {
    test('catalog has 24+ ideas across the ten categories', () {
      expect(kCreatePromptIdeas.length, greaterThanOrEqualTo(24));
      final ids = kCreatePromptIdeas.map((e) => e.id).toSet();
      expect(ids.length, kCreatePromptIdeas.length);
      final categories = createPromptIdeaCategories();
      expect(categories.toSet().length, categories.length);
      expect(
        categories,
        containsAll(<String>[
          'Portrait',
          'Landscape',
          'Anime',
          'Product',
          'Architecture',
          'Fantasy',
          'Cyberpunk',
          'Food',
          '3D Art',
          'Wildlife',
        ]),
      );
      for (final idea in kCreatePromptIdeas) {
        expect(idea.title.trim(), isNotEmpty);
        expect(idea.prompt.trim(), isNotEmpty);
        expect(idea.tag.trim(), isNotEmpty);
      }
    });

    test('idea dimensions, steps, and guidance are in valid ranges', () {
      for (final idea in kCreatePromptIdeas) {
        expect(idea.width % 64, 0, reason: '${idea.id} width');
        expect(idea.height % 64, 0, reason: '${idea.id} height');
        expect(idea.width, inInclusiveRange(768, 1536), reason: idea.id);
        expect(idea.height, inInclusiveRange(768, 1536), reason: idea.id);
        expect(idea.steps, inInclusiveRange(8, 30), reason: idea.id);
        expect(idea.guidance, inInclusiveRange(3.5, 7.0), reason: idea.id);
      }
    });

    test('filterCreatePromptIdeas filters by query and category', () {
      expect(filterCreatePromptIdeas().length, kCreatePromptIdeas.length);
      expect(
        filterCreatePromptIdeas(category: 'All').length,
        kCreatePromptIdeas.length,
      );

      final portraits = filterCreatePromptIdeas(category: 'portrait');
      expect(portraits, isNotEmpty);
      expect(portraits.every((e) => e.category == 'Portrait'), isTrue);

      final dragons = filterCreatePromptIdeas(query: 'DRAGON');
      expect(dragons, isNotEmpty);
      expect(
        dragons.every(
          (e) => '${e.title} ${e.prompt} ${e.category}'
              .toLowerCase()
              .contains('dragon'),
        ),
        isTrue,
      );

      final combined =
          filterCreatePromptIdeas(query: 'neon', category: 'Cyberpunk');
      expect(combined, isNotEmpty);
      expect(combined.every((e) => e.category == 'Cyberpunk'), isTrue);

      expect(filterCreatePromptIdeas(query: 'zzzz-no-such-idea'), isEmpty);
      expect(filterCreatePromptIdeas(category: 'NoSuchCategory'), isEmpty);
    });

    test('randomCreatePromptIdea returns catalog entries and honors seed', () {
      final catalogIds = kCreatePromptIdeas.map((e) => e.id).toSet();
      final first = randomCreatePromptIdea(random: Random(42));
      final second = randomCreatePromptIdea(random: Random(42));
      expect(first, isNotNull);
      expect(first.id, second.id);
      expect(catalogIds, contains(first.id));
      for (var i = 0; i < 40; i++) {
        final pick = randomCreatePromptIdea();
        expect(catalogIds, contains(pick.id));
      }
    });
  });

  // ---------------------------------------------------------------------------
  // Pure list helpers
  // ---------------------------------------------------------------------------

  group('recordPromptInHistory', () {
    test('trims, prepends, dedupes case-insensitively, and ignores short input',
        () {
      final history = <String>['first prompt', 'second prompt'];
      final now = recordPromptInHistory(history, '  third prompt  ');
      expect(now, ['third prompt', 'first prompt', 'second prompt']);

      final dup = recordPromptInHistory(now, 'FIRST PROMPT');
      expect(dup, ['FIRST PROMPT', 'third prompt', 'second prompt']);
      expect(dup.length, 3, reason: 'no case-insensitive duplicate');

      final ignored = recordPromptInHistory(now, '  hi ');
      expect(ignored, now);
      expect(identical(ignored, now), isFalse);
      expect(() => ignored.add('x'), throwsUnsupportedError);
    });

    test('caps at limit and preserves order', () {
      var history = <String>[];
      for (var i = 0; i < 5; i++) {
        history = recordPromptInHistory(history, 'prompt number $i', limit: 3);
      }
      expect(history, [
        'prompt number 4',
        'prompt number 3',
        'prompt number 2',
      ]);
      final capped = recordPromptInHistory(history, 'brand new prompt', limit: 2);
      expect(capped, ['brand new prompt', 'prompt number 4']);
      final zero = recordPromptInHistory(history, 'brand new prompt', limit: 0);
      expect(zero, isEmpty);
    });
  });

  group('upsertSavedPromptInList', () {
    SavedPromptItem item(
      String id,
      String text, {
      String kind = 'image',
      String? title,
      int createdAtMs = 1,
    }) =>
        SavedPromptItem(
          id: id,
          title: title ?? 'Title $id',
          text: text,
          kind: kind,
          createdAtMs: createdAtMs,
        );

    test('prepends new items and moves replaced ids to the front', () {
      var list = <SavedPromptItem>[];
      final a = item('a', 'alpha prompt');
      final b = item('b', 'beta prompt');
      list = upsertSavedPromptInList(list, a);
      list = upsertSavedPromptInList(list, b);
      expect(list.map((e) => e.id), ['b', 'a']);

      final aUpdated = a.copyWith(text: 'alpha prompt v2', title: 'New A');
      list = upsertSavedPromptInList(list, aUpdated);
      expect(list.map((e) => e.id), ['a', 'b']);
      expect(list.first.text, 'alpha prompt v2');
      expect(list.first.title, 'New A');
    });

    test('dedupes exact kind+text case-insensitively and caps at limit', () {
      final a = item('a', 'Glowing Mushroom Forest', kind: 'image');
      final dupDifferentKind =
          item('b', 'glowing mushroom forest', kind: 'video');
      final dupSameKind = item('c', 'GLOWING MUSHROOM FOREST', kind: 'IMAGE');

      var list = upsertSavedPromptInList([], a);
      list = upsertSavedPromptInList(list, dupDifferentKind);
      expect(list.map((e) => e.id), ['b', 'a'],
          reason: 'different kind is not a duplicate');
      list = upsertSavedPromptInList(list, dupSameKind);
      expect(list.map((e) => e.id), ['c', 'b'],
          reason: 'same kind+text replaces the older entry');

      var many = <SavedPromptItem>[];
      for (var i = 0; i < 10; i++) {
        many = upsertSavedPromptInList(many, item('id$i', 'prompt $i'),
            limit: 4);
      }
      expect(many.length, 4);
      expect(many.map((e) => e.id), ['id9', 'id8', 'id7', 'id6']);
    });
  });

  group('SavedPromptItem serialization', () {
    test('round-trips through JSON and copyWith', () {
      const original = SavedPromptItem(
        id: 'sp_1',
        title: 'Neon alley',
        text: 'A neon alley at night',
        kind: 'video',
        createdAtMs: 123456789,
      );
      final copy = original.copyWith(title: 'Neon alley v2');
      expect(copy.id, original.id);
      expect(copy.title, 'Neon alley v2');
      expect(copy.text, original.text);
      expect(copy.kind, original.kind);
      expect(copy.createdAtMs, original.createdAtMs);

      final json = original.toJson();
      final back = SavedPromptItem.fromJson(json);
      expect(back, isNotNull);
      expect(back!.id, original.id);
      expect(back.title, original.title);
      expect(back.text, original.text);
      expect(back.kind, original.kind);
      expect(back.createdAtMs, original.createdAtMs);
    });

    test('fromJson returns null for malformed entries without throwing', () {
      expect(SavedPromptItem.fromJson(<String, dynamic>{}), isNull);
      expect(
        SavedPromptItem.fromJson(<String, dynamic>{'id': null, 'text': 'x'}),
        isNull,
      );
      expect(
        SavedPromptItem.fromJson(<String, dynamic>{'id': 'a', 'text': 42}),
        isNull,
      );
      expect(
        SavedPromptItem.fromJson(<String, dynamic>{'id': '  ', 'text': 'x'}),
        isNull,
      );
      final tolerant = SavedPromptItem.fromJson(<String, dynamic>{
        'id': 'ok',
        'text': 'a very long prompt text that definitely exceeds thirty two chars',
        'kind': 'bogus',
        'createdAtMs': 'not-a-number',
      });
      expect(tolerant, isNotNull);
      expect(tolerant!.title, 'a very long prompt text that def');
      expect(tolerant.kind, 'image');
      expect(tolerant.createdAtMs, 0);
    });

    test('decodeSavedPromptList tolerates corrupt payloads and bad elements', () {
      expect(decodeSavedPromptList(null), isEmpty);
      expect(decodeSavedPromptList(''), isEmpty);
      expect(decodeSavedPromptList('not json {'), isEmpty);
      expect(decodeSavedPromptList('{"id":"a"}'), isEmpty);
      expect(decodeSavedPromptList('[1, "two", null, []]'), isEmpty);

      final mixed = encodeSavedPromptList(const [
        SavedPromptItem(
          id: 'sp_a',
          title: 'A',
          text: 'first prompt',
          kind: 'image',
          createdAtMs: 10,
        ),
      ]);
      expect(decodeSavedPromptList(mixed).length, 1);
      final withBad = '[${mixed.substring(1, mixed.length - 1)},'
          '{"id":null,"text":"bad"},{"id":"sp_b","text":"second"}]';
      final decoded = decodeSavedPromptList(withBad);
      expect(decoded.map((e) => e.id), ['sp_a', 'sp_b']);
    });
  });

  // ---------------------------------------------------------------------------
  // SharedPreferences store
  // ---------------------------------------------------------------------------

  group('CreatePromptStore history', () {
    test('round-trips history, dedupes, caps, and clears per kind', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = CreatePromptStore(prefs: prefs);

      expect(await store.loadHistory('image'), isEmpty);
      expect(await store.recordPrompt('image', '  a red fox in snow  '),
          ['a red fox in snow']);
      final after = await store.recordPrompt('image', 'a red fox in snow');
      expect(after, ['a red fox in snow']);
      await store.recordPrompt('image', 'A RED FOX IN SNOW');
      await store.recordPrompt('image', 'lighthouse at dusk');
      await store.recordPrompt('image', 'no');
      expect(
        await store.loadHistory('image'),
        ['lighthouse at dusk', 'A RED FOX IN SNOW'],
      );

      // Other kinds are isolated.
      expect(await store.loadHistory('video'), isEmpty);
      await store.recordPrompt('video', 'slow orbit around a vase');
      expect(await store.loadHistory('video'), ['slow orbit around a vase']);
      expect((await store.loadHistory('image')).length, 2);

      await store.clearHistory('image');
      expect(await store.loadHistory('image'), isEmpty);
      expect(await store.loadHistory('video'), ['slow orbit around a vase']);
    });

    test('handles wrong-typed and corrupt stored history gracefully', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'create.prompts.v1.history.image': 'garbage not json',
        'create.prompts.v1.history.video': 42,
      });
      final prefs = await SharedPreferences.getInstance();
      final store = CreatePromptStore(prefs: prefs);
      expect(await store.loadHistory('image'), isEmpty);
      expect(await store.loadHistory('video'), isEmpty);

      // A JSON-encoded string list still loads through the fallback.
      SharedPreferences.setMockInitialValues(<String, Object>{
        'create.prompts.v1.history.audio': '["lo-fi rain loop","vinyl crackle"]',
      });
      final p2 = await SharedPreferences.getInstance();
      final s2 = CreatePromptStore(prefs: p2);
      expect(await s2.loadHistory('audio'), ['lo-fi rain loop', 'vinyl crackle']);
    });
  });

  group('CreatePromptStore saved prompts', () {
    test('save, load, filter by kind, and delete persist across instances',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = CreatePromptStore(prefs: prefs);

      final img = await store.savePrompt(
        title: 'Neon alley',
        text: '  a neon alley in the rain  ',
        kind: 'image',
      );
      expect(img.id, startsWith('sp_'));
      expect(img.title, 'Neon alley');
      expect(img.text, 'a neon alley in the rain');
      expect(img.kind, 'image');
      expect(img.createdAtMs, greaterThan(0));

      final untitled = await store.savePrompt(
        title: '   ',
        text: 'A very long prompt that goes well past the thirty-two character '
            'title fallback limit',
        kind: 'video',
      );
      expect(untitled.title.length, lessThanOrEqualTo(32));
      expect(untitled.title, startsWith('A very long prompt'));

      final fresh = CreatePromptStore(prefs: prefs);
      final images = await fresh.loadSavedPrompts('image');
      expect(images.map((e) => e.id), [img.id]);
      final videos = await fresh.loadSavedPrompts('video');
      expect(videos.map((e) => e.id), [untitled.id]);
      expect(await fresh.loadSavedPrompts('audio'), isEmpty);
      expect((await fresh.loadSavedPrompts('')).length, 2);

      await fresh.deleteSavedPrompt(img.id);
      final afterDelete = CreatePromptStore(prefs: prefs);
      expect(await afterDelete.loadSavedPrompts('image'), isEmpty);
      expect((await afterDelete.loadSavedPrompts('video')).single.id,
          untitled.id);
    });

    test('duplicate save of same kind+text keeps the newest entry', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = CreatePromptStore(prefs: prefs);
      final first = await store.savePrompt(
        title: 'Misty forest',
        text: 'misty forest at dawn',
        kind: 'image',
      );
      final second = await store.savePrompt(
        title: 'Misty forest again',
        text: 'MISTY FOREST AT DAWN',
        kind: 'image',
      );
      final items = await CreatePromptStore(prefs: prefs).loadSavedPrompts('image');
      expect(items.length, 1);
      expect(items.single.id, second.id);
      expect(items.single.id, isNot(first.id));
      expect(items.single.title, 'Misty forest again');
    });

    test('corrupt saved payload never throws', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        CreatePromptStore.savedKey: '{not valid json',
      });
      final prefs = await SharedPreferences.getInstance();
      final store = CreatePromptStore(prefs: prefs);
      expect(await store.loadSavedPrompts('image'), isEmpty);
      expect(store.deleteSavedPrompt('missing'), completes);

      SharedPreferences.setMockInitialValues(<String, Object>{
        CreatePromptStore.savedKey: '[{"id":"sp_ok","text":"keep me","kind":"image"}]',
      });
      final p2 = await SharedPreferences.getInstance();
      final s2 = CreatePromptStore(prefs: p2);
      final loaded = await s2.loadSavedPrompts('image');
      expect(loaded.length, 1);
      expect(loaded.single.id, 'sp_ok');
      expect(loaded.single.title, 'keep me');
    });
  });

  group('CreatePromptStore idea flags', () {
    test('star toggle persists across store instances', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = CreatePromptStore(prefs: prefs);

      expect(await store.loadStarredIdeaIds(), isEmpty);
      final on = await store.toggleStarredIdea('anime-rain-street');
      expect(on, {'anime-rain-street'});
      await store.toggleStarredIdea('wildlife-snow-leopard');
      expect(
        await CreatePromptStore(prefs: prefs).loadStarredIdeaIds(),
        {'anime-rain-street', 'wildlife-snow-leopard'},
      );

      final off = await CreatePromptStore(prefs: prefs)
          .toggleStarredIdea('anime-rain-street');
      expect(off, {'wildlife-snow-leopard'});
      expect(
        await CreatePromptStore(prefs: prefs).loadStarredIdeaIds(),
        {'wildlife-snow-leopard'},
      );
    });

    test('hidden idea ids persist across store instances and are idempotent',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = CreatePromptStore(prefs: prefs);

      expect(await store.loadHiddenIdeaIds(), isEmpty);
      await store.hideIdea('food-ramen-still-life');
      await store.hideIdea('food-ramen-still-life');
      final hidden = await store.hideIdea('portrait-neon-rain');
      expect(hidden, {'food-ramen-still-life', 'portrait-neon-rain'});
      expect(
        await CreatePromptStore(prefs: prefs).loadHiddenIdeaIds(),
        {'food-ramen-still-life', 'portrait-neon-rain'},
      );
    });

    test('corrupt idea flag storage returns empty set instead of throwing',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        CreatePromptStore.starredIdeasKey: 'garbage',
        CreatePromptStore.hiddenIdeasKey: 7,
      });
      final prefs = await SharedPreferences.getInstance();
      final store = CreatePromptStore(prefs: prefs);
      expect(await store.loadStarredIdeaIds(), isEmpty);
      expect(await store.loadHiddenIdeaIds(), isEmpty);
      expect(await store.toggleStarredIdea('portrait-window-light'),
          {'portrait-window-light'});
    });
  });
}
