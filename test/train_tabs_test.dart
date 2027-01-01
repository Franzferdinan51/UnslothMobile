import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unsloth_studio/core/app_state.dart';
import 'package:unsloth_studio/core/models.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/train_new_run_tab.dart';
import 'package:unsloth_studio/ui/train_page.dart';
import 'package:unsloth_studio/ui/train_shared.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('training start payload builder', () {
    test('QLoRA SFT on a local dataset sends its server path (never the hashed filename id)', () {
      final local = [
        DatasetItem(
          id: '8b7406_minicpm.jsonl',
          name: 'minicpm.jsonl',
          source: 'upload',
          rows: 100,
          localPath: '/Users/x/.unsloth/studio/assets/datasets/uploads/8b7406_minicpm.jsonl',
        )
      ];
      final body = buildTrainStartPayload(
        modelName: 'unsloth/Qwen3-4B',
        method: 'QLoRA',
        datasetInput: '8b7406_minicpm.jsonl', // old bug passed d.id into the text field
        localDatasets: local,
        learningRate: '2e-4',
        gradAccum: 4,
      );
      expect(body['training_type'], 'LoRA/QLoRA');
      expect(body['load_in_4bit'], isTrue);
      expect(body['use_lora'], isTrue);
      expect(body['train_on_completions'], isTrue);
      expect(body['learning_rate'], isA<String>());
      expect(body['local_datasets'], ['/Users/x/.unsloth/studio/assets/datasets/uploads/8b7406_minicpm.jsonl']);
      expect(body.containsKey('hf_dataset'), isFalse);
      expect(body['project_name'], isNull);
    });

    test('HF repo id routes to hf_dataset and full finetune disables LoRA', () {
      final body = buildTrainStartPayload(
        modelName: 'meta/llama',
        method: 'Full finetune',
        datasetInput: 'owner/repo',
        formatType: 'alpaca',
      );
      expect(body['training_type'], 'Full Finetuning');
      expect(body['use_lora'], isFalse);
      expect(body.containsKey('lora_r'), isFalse);
      expect(body['hf_dataset'], 'owner/repo');
      expect(body.containsKey('local_datasets'), isFalse);
    });

    test('Continued Pretraining defaults to raw format without completion masking', () {
      final body = buildTrainStartPayload(
        modelName: 'm',
        method: 'Continued Pretraining',
        datasetInput: 'ref:abc123',
      );
      expect(body['training_type'], 'Continued Pretraining');
      expect(body['format_type'], 'raw');
      expect(body['train_on_completions'], isFalse);
      expect(body['local_datasets'], ['ref:abc123']);
    });

    test('GRPO / DPO set rl_method and disable completion masking and packing', () {
      for (final entry in trainRlMethods.entries) {
        final body = buildTrainStartPayload(
          modelName: 'm',
          method: entry.key,
          datasetInput: 'owner/dataset',
          formatType: 'chatml',
          trainOnCompletions: null,
        );
        expect(body['rl_method'], entry.value);
        expect(body['training_type'], 'LoRA/QLoRA');
        expect(body['train_on_completions'], isFalse);
        expect(body['packing'], isFalse);
        expect(body['use_lora'], isTrue);
      }
    });

    test('advanced options only emitted when set', () {
      final body = buildTrainStartPayload(
        modelName: 'm',
        method: 'LoRA',
        datasetInput: 'owner/ds',
        maxSteps: 120,
        warmupSteps: 20,
        targetModulesCsv: 'q_proj, v_proj, ',
        useRslora: true,
        loraBasePrecision: 'fp8',
      );
      expect(body['max_steps'], 120);
      expect(body['warmup_steps'], 20);
      expect(body['target_modules'], ['q_proj', 'v_proj']);
      expect(body['use_rslora'], isTrue);
      expect(body['lora_base_precision'], 'fp8');

      final bare = buildTrainStartPayload(modelName: 'm', method: 'LoRA');
      expect(bare.containsKey('max_steps'), isFalse);
      expect(bare.containsKey('warmup_steps'), isFalse);
      expect(bare.containsKey('target_modules'), isFalse);
    });
  });

  group('run helpers', () {
    test('cleanRunConfigForDraft drops server-only snapshot and resume paths', () {
      final cleaned = cleanRunConfigForDraft({
        'model_name': 'm',
        'training_type': 'LoRA/QLoRA',
        'learning_rate': 0.0001,
        'model_local_path': '/tmp/snap',
        'dataset_local_path': '/tmp/ds',
        'resume_from_checkpoint': 'ref:old',
        'resource_provenance': {'x': 1},
        'output_dir': 'ref:dir',
      });
      expect(cleaned['model_name'], 'm');
      expect(cleaned.containsKey('model_local_path'), isFalse);
      expect(cleaned.containsKey('dataset_local_path'), isFalse);
      expect(cleaned.containsKey('resume_from_checkpoint'), isFalse);
      expect(cleaned.containsKey('resource_provenance'), isFalse);
      expect(cleaned.containsKey('output_dir'), isFalse);
    });

    test('formatTrainTimestamp converts ISO strings and handles blanks', () {
      final formatted = formatTrainTimestamp('2026-12-16T03:41:31.541817+00:00');
      expect(formatted, matches(RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$')));
      expect(formatTrainTimestamp(''), '—');
    });

    test('extractCheckpointOptions flattens checkpoint groups safely', () {
      final opts = extractCheckpointOptions({
        'models': [
          {
            'name': 'run1',
            'checkpoints': [
              {'display_name': 'checkpoint-100', 'path': '/out/run1/checkpoint-100', 'loss': 0.5},
              {'display_name': 'broken', 'path': ''},
            ]
          }
        ]
      });
      expect(opts, hasLength(1));
      expect(opts.first.path, '/out/run1/checkpoint-100');
      expect(opts.first.loss, 0.5);
    });

    test('tokenPreviewSamples finds top-level and nested samples', () {
      final top = tokenPreviewSamples({
        'tokens': [
          [1, 'hello', false],
          [2, ' world', true]
        ],
        'num_tokens': 2,
        'num_trained': 1,
      });
      expect(top, hasLength(1));
      final nested = tokenPreviewSamples({
        'samples': [
          {
            'tokens': [
              [1, 'a', true]
            ]
          }
        ]
      });
      expect(nested, hasLength(1));
      expect(tokenPreviewSamples({}), isEmpty);
    });
  });

  testWidgets('New run tab: chips, seed config and advanced section work without overflow', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final seed = ValueNotifier<Map<String, dynamic>?>(null);
    addTearDown(seed.dispose);
    tester.view.physicalSize = const Size(1200, 2700); // tall logical 400x900 portrait
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
          home: Scaffold(body: TrainNewRunTab(seedListenable: seed)),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('GRPO'), findsOneWidget);
    await tester.tap(find.text('GRPO'));
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Seed a saved config from History "Use in New run".
    seed.value = {
      'model_name': 'mlx-community/MiniCPM5-2B-8bit',
      'training_type': 'LoRA/QLoRA',
      'format_type': 'chatml',
      'learning_rate': '0.0001',
      'lora_r': 32,
      'batch_size': 2,
      'local_datasets': ['/server/path/train.jsonl'],
    };
    await tester.pump();

    final fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    final texts = fields.map((f) => f.controller?.text).toList();
    expect(texts, contains('mlx-community/MiniCPM5-2B-8bit'));
    expect(texts, contains('/server/path/train.jsonl'));
    expect(texts, contains('32'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('New run tab fits landscape (844x390) without layout exceptions', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(2532, 1170);
    tester.view.devicePixelRatio = 3.0; // 844 x 390 logical landscape
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
          home: const Scaffold(body: TrainNewRunTab()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('MODEL'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TrainPage exposes all five tabs including the existing four', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState();
    tester.view.physicalSize = const Size(1200, 2700);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: false),
          home: const TrainPage(),
        ),
      ),
    );
    await tester.pump();
    for (final label in ['Live', 'History', 'New run', 'Image LoRA', 'Export']) {
      expect(find.text(label), findsWidgets, reason: 'missing tab $label');
    }
    // Navigate to New run (index 2) and Image LoRA / Export labels in TabBar exist.
    await tester.tap(find.widgetWithText(Tab, 'New run'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('METHOD'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
