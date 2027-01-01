import 'package:flutter/material.dart';

import '../core/models.dart';
import '../theme/app_theme.dart';

/// Studio `/api/train/start` training_type enum mapping.
String trainingTypeForMethod(String method) {
  if (method == 'Full finetune') return 'Full Finetuning';
  if (method == 'Continued Pretraining') return 'Continued Pretraining';
  return 'LoRA/QLoRA';
}

const Map<String, String> trainRlMethods = {
  'GRPO': 'grpo',
  'DPO': 'dpo',
  'ORPO': 'orpo',
  'KTO': 'kto',
};

bool isRlMethod(String method) => trainRlMethods.containsKey(method);

const List<String> trainMethodChoices = [
  'QLoRA',
  'LoRA',
  'Full finetune',
  'Continued Pretraining',
  'GRPO',
  'DPO',
  'ORPO',
  'KTO',
];

/// Maps a typed/picked dataset string to Studio's `local_datasets` or `hf_dataset`.
({bool isLocal, String value}) resolveDatasetSelection(String input, List<DatasetItem> local) {
  final v = input.trim();
  if (v.isEmpty) return (isLocal: false, value: '');
  for (final d in local) {
    if (d.id == v || d.localPath == v || d.name == v || (d.datasetRef.isNotEmpty && d.datasetRef == v)) {
      final ref = d.datasetRef;
      if (ref.isNotEmpty) return (isLocal: true, value: ref);
    }
  }
  if (v.startsWith('/') || v.startsWith('ref:') || v.startsWith('~/')) {
    return (isLocal: true, value: v);
  }
  return (isLocal: false, value: v);
}

/// Builds a valid `TrainingStartRequest` body for `/api/train/start`.
Map<String, dynamic> buildTrainStartPayload({
  required String modelName,
  required String method,
  String datasetInput = '',
  List<DatasetItem> localDatasets = const [],
  String formatType = 'auto',
  String projectName = '',
  String learningRate = '2e-4',
  int numEpochs = 1,
  int maxSeqLength = 2048,
  int batchSize = 1,
  int gradAccum = 1,
  int loraR = 16,
  int loraAlpha = 16,
  double loraDropout = 0.0,
  bool? trainOnCompletions,
  bool packing = true,
  int? maxSteps,
  int saveSteps = 100,
  int saveTotalLimit = 2,
  int warmupSteps = 0,
  double? weightDecay,
  String optim = 'adamw_8bit',
  String lrSchedulerType = 'linear',
  int randomSeed = 3407,
  bool useRslora = false,
  bool useDora = false,
  String? resumeFromCheckpoint,
  String targetModulesCsv = '',
  double? maxGradNorm,
  String? loraBasePrecision,
}) {
  final rl = trainRlMethods[method];
  final type = trainingTypeForMethod(method);
  final isCpt = type == 'Continued Pretraining';
  final useLora = !type.startsWith('Full') && !(isCpt && rl == null);
  final resolvedFormat = isCpt && formatType == 'auto' ? 'raw' : formatType;
  // Completion masking only applies to supervised chat/instruction formats —
  // never to raw continued pretraining or RL objectives.
  final maskCompletions = trainOnCompletions ??
      (rl == null && !isCpt && resolvedFormat != 'raw');

  final payload = <String, dynamic>{
    'model_name': modelName.trim(),
    'training_type': type,
    'format_type': resolvedFormat,
    'load_in_4bit': method == 'QLoRA' || method == 'LoRA' || rl != null,
    'use_lora': useLora,
    'max_seq_length': maxSeqLength > 0 ? maxSeqLength : 2048,
    'num_epochs': numEpochs > 0 ? numEpochs : 1,
    'learning_rate': learningRate.trim().isEmpty ? '2e-4' : learningRate.trim(),
    'batch_size': batchSize > 0 ? batchSize : 1,
    'gradient_accumulation_steps': gradAccum > 0 ? gradAccum : 1,
    'packing': isCpt ? packing : (rl != null ? false : packing),
    'train_on_completions': maskCompletions,
    'random_seed': randomSeed,
    'optim': optim,
    'lr_scheduler_type': lrSchedulerType,
    'save_steps': saveSteps > 0 ? saveSteps : 100,
    'save_total_limit': saveTotalLimit > 0 ? saveTotalLimit : 2,
  };

  final proj = projectName.trim();
  payload['project_name'] = proj.isEmpty ? null : proj;

  if (useLora) {
    payload['lora_r'] = loraR > 0 ? loraR : 16;
    payload['lora_alpha'] = loraAlpha > 0 ? loraAlpha : loraR;
    payload['lora_dropout'] = loraDropout;
    if (useRslora) payload['use_rslora'] = true;
    if (useDora) payload['use_dora'] = true;
    final targets = targetModulesCsv
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (targets.isNotEmpty) payload['target_modules'] = targets;
    if (loraBasePrecision != null && loraBasePrecision.isNotEmpty) {
      payload['lora_base_precision'] = loraBasePrecision;
    }
  }

  if (rl != null) {
    payload['rl_method'] = rl;
  }

  final sel = resolveDatasetSelection(datasetInput, localDatasets);
  if (sel.value.isNotEmpty) {
    if (sel.isLocal) {
      payload['local_datasets'] = [sel.value];
    } else {
      payload['hf_dataset'] = sel.value;
    }
  }

  if (maxSteps != null && maxSteps > 0) payload['max_steps'] = maxSteps;
  if (warmupSteps > 0) payload['warmup_steps'] = warmupSteps;
  if (weightDecay != null) payload['weight_decay'] = weightDecay;
  if (maxGradNorm != null && maxGradNorm > 0) payload['max_grad_norm'] = maxGradNorm;
  if (resumeFromCheckpoint != null && resumeFromCheckpoint.isNotEmpty) {
    payload['resume_from_checkpoint'] = resumeFromCheckpoint;
  }
  return payload;
}

/// Extracts a clean, editable draft from a run's saved server config.
/// Drops server-resolved snapshot paths and provenance so re-runs don't pin stale caches.
Map<String, dynamic> cleanRunConfigForDraft(Map<String, dynamic> config) {
  const allowed = [
    'model_name',
    'project_name',
    'training_type',
    'format_type',
    'rl_method',
    'load_in_4bit',
    'max_seq_length',
    'hf_dataset',
    'local_datasets',
    'num_epochs',
    'max_steps',
    'learning_rate',
    'batch_size',
    'gradient_accumulation_steps',
    'lora_r',
    'lora_alpha',
    'lora_dropout',
    'packing',
    'optim',
    'lr_scheduler_type',
    'warmup_steps',
    'weight_decay',
    'save_steps',
    'save_total_limit',
    'random_seed',
    'train_on_completions',
    'use_lora',
    'use_rslora',
    'use_dora',
    'target_modules',
  ];
  final out = <String, dynamic>{};
  for (final k in allowed) {
    if (config.containsKey(k) && config[k] != null) out[k] = config[k];
  }
  if (out['project_name'] != null) {
    out['project_name'] = '${out['project_name']}-rerun'.length > 80
        ? '${out['project_name']!.toString().substring(0, 73)}-rerun'
        : '${out['project_name']}-rerun';
  }
  return out;
}

/// Formats Studio's ISO-8601 UTC timestamps into readable local time.
String formatTrainTimestamp(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return '—';
  final dt = DateTime.tryParse(s);
  if (dt == null) return s;
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
}

class TrainCheckpointOption {
  final String group;
  final String name;
  final String path;
  final double? loss;
  const TrainCheckpointOption({required this.group, required this.name, required this.path, this.loss});
}

/// Flattens `/api/models/checkpoints` response into picker options.
List<TrainCheckpointOption> extractCheckpointOptions(Map<String, dynamic> json) {
  final out = <TrainCheckpointOption>[];
  final groups = json['models'];
  if (groups is! List) return out;
  for (final g in groups) {
    if (g is! Map) continue;
    final groupName = (g['name'] ?? '').toString();
    final cps = g['checkpoints'];
    if (cps is! List) continue;
    for (final c in cps) {
      if (c is! Map) continue;
      final path = (c['path'] ?? '').toString();
      if (path.isEmpty) continue;
      final lossRaw = c['loss'];
      out.add(TrainCheckpointOption(
        group: groupName,
        name: (c['display_name'] ?? groupName).toString(),
        path: path,
        loss: lossRaw is num ? lossRaw.toDouble() : double.tryParse('${lossRaw ?? ''}'),
      ));
    }
  }
  return out;
}

/// Reusable compact numeric +/- stepper.
class TrainStepper extends StatelessWidget {
  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  const TrainStepper({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.6))),
        const SizedBox(height: 4),
        Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: context.isDark ? const Color(0xFF222222) : const Color(0xFFF4F4F2),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: value > min ? () => onChanged(value - 1) : null,
                icon: const Icon(Icons.remove_rounded, size: 17),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 30),
              ),
              Expanded(
                child: Text('$value',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                    overflow: TextOverflow.ellipsis),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: value < max ? () => onChanged(value + 1) : null,
                icon: const Icon(Icons.add_rounded, size: 17),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 30),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class TrainMetricChip extends StatelessWidget {
  final String label;
  final String value;
  const TrainMetricChip({super.key, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.5))),
          const SizedBox(height: 2),
          Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}


/// Extracts the token rows `[tokenId, text, trained]` for preview samples from
/// Studio's `/api/train/token-preview` response (top-level or inside a samples list).
List<Map<String, dynamic>> tokenPreviewSamples(Map<String, dynamic> json) {
  List<Map<String, dynamic>> fromList(dynamic list) {
    if (list is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final item in list) {
      if (item is Map && item['tokens'] is List) {
        out.add(Map<String, dynamic>.from(item));
      }
    }
    return out;
  }

  if (json['tokens'] is List) return [Map<String, dynamic>.from(json)];
  for (final key in ['samples', 'rows', 'examples', 'previews', 'items', 'results']) {
    final v = json[key];
    if (v is List) {
      final found = fromList(v);
      if (found.isNotEmpty) return found;
      // Sometimes `samples` wraps sample text separately from a shared token list.
      if (v.isNotEmpty && v.first is Map && v.first['token_data'] is List) {
        return [for (final e in v) Map<String, dynamic>.from(e as Map)];
      }
    }
  }
  final nested = json['preview'] ?? json['data'] ?? json['result'];
  if (nested is Map && !identical(nested, json)) {
    return tokenPreviewSamples(Map<String, dynamic>.from(nested));
  }
  return const [];
}

/// Numeric formatting for text controllers (avoids turning 16 into "16.0").
String trainNumText(dynamic v, String fallback) {
  if (v == null) return fallback;
  if (v is int) return '$v';
  if (v is double) return v % 1 == 0 ? v.toStringAsFixed(0) : '$v';
  final s = v.toString();
  return s.isEmpty ? fallback : s;
}
