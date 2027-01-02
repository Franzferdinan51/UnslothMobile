import 'system_prompt.dart';

/// Per-chat options that map onto Unsloth Studio's chat request fields
/// (`/api/inference/chat/completions`): thinking, built-in tools, MCP
/// connectors, knowledge-base scope and sampling parameters.
class ChatOptions {
  /// System prompt sent ahead of the conversation.
  String systemPrompt;

  /// Whether the model is allowed to think (`enable_thinking`).
  bool thinking;

  /// `reasoning_effort` sent when [thinking] is on: low | medium | high.
  String reasoningEffort;

  /// Built-in Studio tools enabled for this chat.
  /// Keys: web_search, code_execution, image_generation, video_generation,
  /// ask_user, task_list, chat_history, skills.
  Set<String> tools;

  /// Deep research mode (`deep_research_armed`).
  bool deepResearch;

  /// MCP connector tools (`mcp_enabled` + `mcp_server_ids`).
  bool mcpEnabled;
  Set<String> mcpServerIds;

  /// Tool permission mode: auto | ask | off.
  String permissionMode;

  /// Ground answers in a knowledge base (`search_knowledge_base` + `rag_scope`).
  bool searchKnowledge;
  String? kbId;
  int ragTopK;

  // Sampling
  double temperature;
  double topP;
  double topK;
  double minP;
  double repetitionPenalty;
  int? maxTokens;
  int? seed;

  ChatOptions({
    this.systemPrompt = defaultSystemPrompt,
    this.thinking = true,
    this.reasoningEffort = 'medium',
    Set<String>? tools,
    this.deepResearch = true,
    this.mcpEnabled = false,
    Set<String>? mcpServerIds,
    this.permissionMode = 'auto',
    this.searchKnowledge = true,
    this.kbId,
    this.ragTopK = 5,
    this.temperature = 0.7,
    this.topP = 0.95,
    this.topK = 20,
    this.minP = 0.01,
    this.repetitionPenalty = 1.0,
    this.maxTokens,
    this.seed,
  })  : tools = tools ?? <String>{
          'web_search',
          'code_execution',
          'image_generation',
          'ask_user',
          'task_list',
          'chat_history',
          'skills',
        },
        mcpServerIds = mcpServerIds ?? <String>{};

  bool get hasTools => tools.isNotEmpty || deepResearch || mcpEnabled || searchKnowledge;

  /// Short labels of the tools that are switched on, for the composer chips.
  List<String> get activeChips => [
        if (tools.contains('web_search')) 'Web search',
        if (tools.contains('code_execution')) 'Code',
        if (tools.contains('image_generation')) 'Images',
        if (tools.contains('video_generation')) 'Video',
        if (tools.contains('ask_user')) 'Ask me',
        if (tools.contains('task_list')) 'Tasks',
        if (tools.contains('chat_history')) 'Chat search',
        if (tools.contains('skills')) 'Skills',
        if (searchKnowledge) 'Knowledge',
        if (mcpEnabled) 'MCP',
        if (deepResearch) 'Deep research',
      ];

  ChatOptions copy() => ChatOptions(
        systemPrompt: systemPrompt,
        thinking: thinking,
        reasoningEffort: reasoningEffort,
        tools: {...tools},
        deepResearch: deepResearch,
        mcpEnabled: mcpEnabled,
        mcpServerIds: {...mcpServerIds},
        permissionMode: permissionMode,
        searchKnowledge: searchKnowledge,
        kbId: kbId,
        ragTopK: ragTopK,
        temperature: temperature,
        topP: topP,
        topK: topK,
        minP: minP,
        repetitionPenalty: repetitionPenalty,
        maxTokens: maxTokens,
        seed: seed,
      );

  /// Round-trip shape for per-chat persistence (SharedPreferences).
  Map<String, dynamic> toJson() => {
        'systemPrompt': systemPrompt,
        'thinking': thinking,
        'reasoningEffort': reasoningEffort,
        'tools': tools.toList(),
        'deepResearch': deepResearch,
        'mcpEnabled': mcpEnabled,
        'mcpServerIds': mcpServerIds.toList(),
        'permissionMode': permissionMode,
        'searchKnowledge': searchKnowledge,
        if (kbId != null) 'kbId': kbId,
        'ragTopK': ragTopK,
        'temperature': temperature,
        'topP': topP,
        'topK': topK,
        'minP': minP,
        'repetitionPenalty': repetitionPenalty,
        if (maxTokens != null) 'maxTokens': maxTokens,
        if (seed != null) 'seed': seed,
      };

  factory ChatOptions.fromJson(Map<String, dynamic> j) {
    final d = ChatOptions();
    double asD(dynamic v, double f) => v is num ? v.toDouble() : f;
    int? asI(dynamic v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
    return ChatOptions(
      systemPrompt: j['systemPrompt'] is String ? j['systemPrompt'] as String : d.systemPrompt,
      thinking: j['thinking'] is bool ? j['thinking'] as bool : d.thinking,
      reasoningEffort: j['reasoningEffort'] is String ? j['reasoningEffort'] as String : d.reasoningEffort,
      tools: j['tools'] is List ? (j['tools'] as List).map((e) => '$e').toSet() : d.tools,
      deepResearch: j['deepResearch'] is bool ? j['deepResearch'] as bool : d.deepResearch,
      mcpEnabled: j['mcpEnabled'] is bool ? j['mcpEnabled'] as bool : d.mcpEnabled,
      mcpServerIds: j['mcpServerIds'] is List ? (j['mcpServerIds'] as List).map((e) => '$e').toSet() : <String>{},
      permissionMode: j['permissionMode'] is String ? j['permissionMode'] as String : d.permissionMode,
      searchKnowledge: j['searchKnowledge'] is bool ? j['searchKnowledge'] as bool : d.searchKnowledge,
      kbId: j['kbId'] is String ? j['kbId'] as String : null,
      ragTopK: asI(j['ragTopK']) ?? d.ragTopK,
      temperature: asD(j['temperature'], d.temperature),
      topP: asD(j['topP'], d.topP),
      topK: asD(j['topK'], d.topK),
      minP: asD(j['minP'], d.minP),
      repetitionPenalty: asD(j['repetitionPenalty'], d.repetitionPenalty),
      maxTokens: asI(j['maxTokens']),
      seed: asI(j['seed']),
    );
  }

  /// Extra fields merged into the chat completion request body.
  Map<String, dynamic> toRequest() {
    final m = <String, dynamic>{};
    // Sampling
    m['temperature'] = temperature;
    m['top_p'] = topP;
    m['top_k'] = topK.round();
    m['min_p'] = minP;
    m['repetition_penalty'] = repetitionPenalty;
    if (maxTokens != null && maxTokens! > 0) m['max_tokens'] = maxTokens;
    if (seed != null) m['seed'] = seed;
    // Thinking
    m['enable_thinking'] = thinking;
    if (thinking) m['reasoning_effort'] = reasoningEffort;
    // Tools
    if (hasTools) {
      // Exact Studio tool names — the server filters ALL_TOOLS by these, and
      // silently drops anything it does not know. Images are the media chat
      // tools generate_image / edit_picture (not 'image_generation', which is
      // only a hosted-provider hint); video is generate_video; the task list
      // is update_todos; ask_user lets the model stop and offer choices.
      final enabled = <String>[
        if (searchKnowledge) 'search_knowledge_base',
        if (tools.contains('web_search')) 'web_search',
        if (tools.contains('code_execution')) ...[
          'python',
          'terminal',
          'edit_file',
          'view_image',
        ],
        if (tools.contains('image_generation')) ...[
          'generate_image',
          'edit_picture',
          'image_generation',
        ],
        if (tools.contains('video_generation')) 'generate_video',
        if (tools.contains('ask_user')) 'ask_user',
        if (tools.contains('task_list')) 'update_todos',
        if (tools.contains('chat_history')) 'search_conversation',
        if (tools.contains('skills')) ...['read_skill', 'create_skill'],
      ];
      m['enable_tools'] = true;
      m['enabled_tools'] = enabled;
      // Flipping MCP on is enough: no ids means every enabled server on the
      // Studio host is used (mcp_server_ids narrows it to a picked subset).
      m['mcp_enabled'] = mcpEnabled;
      if (mcpEnabled && mcpServerIds.isNotEmpty) {
        m['mcp_server_ids'] = mcpServerIds.toList();
      }
      // 'auto' = pause only before high-risk tools, 'ask' = pause before every
      // tool, 'off' = never pause. Studio enables the confirmation gate from
      // the mode alone (streaming requests only — we send X-Unsloth-Events).
      m['permission_mode'] = permissionMode;
      if (deepResearch) m['deep_research_armed'] = true;
      if (searchKnowledge) {
        m['rag_scope'] = {
          if (kbId != null && kbId!.isNotEmpty) 'kb_id': kbId,
          'default_top_k': ragTopK,
          'mode': 'auto',
        };
      }
    } else {
      m['enable_tools'] = false;
    }
    return m;
  }
}
