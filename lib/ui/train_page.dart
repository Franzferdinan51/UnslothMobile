import 'package:flutter/material.dart';

import 'train_diffusion_tab.dart';
import 'train_export_tab.dart';
import 'train_history_tab.dart';
import 'train_live_tab.dart';
import 'train_new_run_tab.dart';

/// Training hub with five tabs: Live, History, New run, Image LoRA and Export.
class TrainPage extends StatefulWidget {
  const TrainPage({super.key});

  @override
  State<TrainPage> createState() => _TrainPageState();
}

class _TrainPageState extends State<TrainPage> with TickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 5, vsync: this);
  final TextEditingController _exportCheckpointController = TextEditingController();
  final TextEditingController _exportDirController = TextEditingController();
  final ValueNotifier<Map<String, dynamic>?> _newRunSeed = ValueNotifier<Map<String, dynamic>?>(null);
  final ValueNotifier<int> _liveRefreshTick = ValueNotifier<int>(0);

  @override
  void dispose() {
    _tabs.dispose();
    _exportCheckpointController.dispose();
    _exportDirController.dispose();
    _newRunSeed.dispose();
    _liveRefreshTick.dispose();
    super.dispose();
  }

  void _openTab(int index) {
    if (!mounted) return;
    _tabs.animateTo(index);
  }

  void _exportCheckpoint(String checkpointPath, {String suggestedDir = ''}) {
    _exportCheckpointController.text = checkpointPath;
    if (suggestedDir.isNotEmpty) {
      _exportDirController.text = suggestedDir;
    } else if (_exportDirController.text.trim().isEmpty) {
      _exportDirController.text = '${checkpointPath.replaceAll(RegExp(r'/checkpoint-\d+/?$'), '')}_export';
    }
    _openTab(4);
  }

  void _rerunConfig(Map<String, dynamic> config) {
    _newRunSeed.value = config;
    _openTab(2);
  }

  void _runStarted() {
    _liveRefreshTick.value = _liveRefreshTick.value + 1;
    _openTab(0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Train'),
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorSize: TabBarIndicatorSize.label,
          dividerColor: Colors.transparent,
          labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          unselectedLabelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          tabs: const [
            Tab(text: 'Live'),
            Tab(text: 'History'),
            Tab(text: 'New run'),
            Tab(text: 'Image LoRA'),
            Tab(text: 'Export'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          TrainLiveTab(
            refreshTick: _liveRefreshTick,
            onOpenNewRun: () => _openTab(2),
            onOpenHistory: () => _openTab(1),
          ),
          TrainHistoryTab(
            onExportCheckpoint: _exportCheckpoint,
            onRerunConfig: _rerunConfig,
            onOpenNewRun: () => _openTab(2),
            onResumed: _runStarted,
          ),
          TrainNewRunTab(
            seedListenable: _newRunSeed,
            onStarted: _runStarted,
          ),
          const TrainDiffusionTab(),
          TrainExportTab(
            checkpointController: _exportCheckpointController,
            outputDirController: _exportDirController,
          ),
        ],
      ),
    );
  }
}
