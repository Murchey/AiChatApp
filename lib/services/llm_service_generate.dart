part of 'llm_service.dart';

/// Whether a projected user message contains text or a visual attachment.
bool hasUsableUserMessage(Map<String, Object> message) {
  if (message['role'] != 'user') return false;
  final content = message['content'];
  if (LLMService._contentToPlainText(content).trim().isNotEmpty) return true;
  return content is List &&
      content.any((part) =>
          part is Map &&
          part['type'] == 'image_url' &&
          LLMService._imagePartUrl(part).trim().isNotEmpty);
}

  Future<ProactiveResult> generateMessages({
    required ApiModel model,
    required String systemPrompt,
    List<Map<String, Object>> historyMessages = const [],
    String outputInstruction = '',
    bool roleplayMode = false,
    bool isGeneralAgent = false,
    UsageCallback? onUsage,
    ChatAdvancedOptions? advancedOptions,
  }) async {
    final messages = [
      if (!isGeneralAgent || systemPrompt.trim().isNotEmpty)
        {'role': 'system', 'content': systemPrompt},
      ...historyMessages,
      if (!isGeneralAgent && outputInstruction.trim().isNotEmpty)
        {'role': 'user', 'content': outputInstruction.trim()},
    ];
    if (!messages.any(hasUsableUserMessage)) {
      throw const LLMException('没有可回复的用户消息');
    }
    final completion = await LLMService._fetchWithKimiFallback(
      model: model,
      onUsage: onUsage,
      messages: messages,
      maxTokens: 1024,
      advancedOptions: advancedOptions,
    );
    final raw = completion.content;
    debugPrint('[LLMService] 模型原始响应: $raw');
    final parsed =
        isGeneralAgent
            ? [raw]
            : roleplayMode
                ? LLMService.parseRoleplayMessage(raw)
                : LLMService.parseMessages(raw);
    // 用户配置的「AI 回复正则清洗」只作用于解析后的最终正文；
    // 清洗后为空的消息会被丢弃。
    final result = advancedOptions?.cleanReplies(parsed) ?? parsed;
    debugPrint('[LLMService] 解析结果(${result.length}条): $result');
    return ProactiveResult(
      result,
      completion.usage,
      reasoningContent: completion.reasoningContent,
      reasoningDurationMs: completion.reasoningDurationMs,
    );
  }

  /// 为语C正文回复提供 4 个可继续推进剧情的候选行动。
  /// 候选项仅用于填入输入框，不会写入聊天记录。
  Future<ProactiveResult> generateRoleplayChoices({
    required ApiModel model,
    required String systemPrompt,
    required List<Map<String, String>> historyMessages,
    UsageCallback? onUsage,
  }) async {
    const instruction = '【系统指令】基于当前语C剧情，给用户提供恰好 4 个可选的下一步行动或台词。\n'
        '要求：\n'
        '1. 每一条都必须是用户可以直接发出的具体内容（完整台词，或「（动作）台词」式行动），'
        '点一下就能发进聊天，不要概括、不要抽象标签。\n'
        '2. 禁止「关心对方」「继续询问」「转移话题」这类概括；'
        '要写成具体话或具体动作。\n'
        '3. 四条尽量方向不同（如：靠近 / 试探 / 拒绝 / 旁敲侧击），但每条都仍要具体。\n'
        '4. 不要替用户决定结果，不要写对方的反应。\n'
        '示例（好）：「你最近是不是瞒着我什么？」'
        '「（不动声色地把茶杯推近）先喝口热的。」\n'
        '示例（坏）：「询问对方」「表达关心」「继续对话」。\n'
        '只输出 JSON 字符串数组，例如：["台词或行动1","台词或行动2","台词或行动3","台词或行动4"]，不要输出其他内容。';
    final completion = await LLMService._fetchWithKimiFallback(
      model: model,
      onUsage: onUsage,
      messages: [
        {'role': 'system', 'content': systemPrompt},
        ...historyMessages,
        {'role': 'user', 'content': instruction},
      ],
      maxTokens: 400,
      initialTemperature: 0.7,
    );
    return ProactiveResult(
      LLMService.parseMessages(completion.content).take(4).toList(),
      completion.usage,
    );
  }

  /// 剧情建议：基于当前聊天上下文（可附用户补充）生成可直接填入输入框的建议。
  /// 语C / 短信通用；建议写成用户可以直接发出的内容，用来指导 AI 继续推进对话。
  /// 不会写入聊天记录。
  Future<ProactiveResult> generatePlotSuggestions({
    required ApiModel model,
    required String systemPrompt,
    required List<Map<String, String>> historyMessages,
    String userSupplement = '',
    bool roleplayMode = false,
    UsageCallback? onUsage,
  }) async {
    final supplement = userSupplement.trim();
    final supplementBlock = supplement.isEmpty
        ? ''
        : '\n\n用户的补充（必须融入建议，不可忽略）：\n$supplement';
    final instruction = (roleplayMode
            ? '【系统指令】你是剧情导演，不是角色本人。基于当前语C剧情，'
                '给用户提供恰好 3 条剧情建议，帮用户决定下一步怎么推进故事，'
                '用户选一条发出后即可指导 AI 沿该方向继续聊天。\n'
                '要求：\n'
                '1. 每条建议都是用户可以直接发出的内容：完整台词，或「（动作）台词」式剧情行动。\n'
                '2. 三条方向不同（如：推进主线 / 拉近关系 / 制造冲突），但都要具体、可发送。\n'
                '3. 不要替用户决定结果，不要写对方的反应。\n'
                '示例（好）：「（把密信推到桌上）这封信是谁送来的？」'
                '「我今晚就走，你别拦我。」\n'
                '示例（坏）：「推进主线」「继续发展关系」。\n'
                '只输出 JSON 字符串数组，例如：["建议1","建议2","建议3"]，不要输出其他内容。'
            : '【系统指令】你是对话剧情顾问，不是聊天对方。基于当前聊天记录，'
                '给用户提供恰好 3 条剧情建议，帮用户想好下一句怎么回，'
                '用户选一条发出后即可指导 AI 沿该方向继续聊下去。\n'
                '要求：\n'
                '1. 每条建议都是用户可以直接发出的消息内容（口语、符合当前聊天氛围）。\n'
                '2. 三条方向不同（如：顺着话题深入 / 抛出新话题 / 暗示下一步安排），但都要具体、可发送。\n'
                '3. 不要写对方的回复，禁止「继续聊」「关心对方」这类概括标签。\n'
                '示例（好）：「刚下班，今天那家店还开着吗？」'
                '「上次你说的事，后来怎么样了？」\n'
                '示例（坏）：「继续话题」「询问近况」。\n'
                '只输出 JSON 字符串数组，例如：["建议1","建议2","建议3"]，不要输出其他内容。') +
        supplementBlock;
    final completion = await LLMService._fetchWithKimiFallback(
      model: model,
      onUsage: onUsage,
      messages: [
        {'role': 'system', 'content': systemPrompt},
        ...historyMessages,
        {'role': 'user', 'content': instruction},
      ],
      maxTokens: 600,
      initialTemperature: 0.8,
    );
    return ProactiveResult(
      LLMService.parseMessages(completion.content).take(4).toList(),
      completion.usage,
    );
  }

  /// 记忆点自动托管：让「剧情记录员」基于最近对话与现有 AI 托管剧情记录，
  /// 输出对该记录列表的 JSON 操作数组（add/update/delete）。
  ///
  /// [historyMessages] 为最近的对话历史（user/assistant）；
  /// [existingRecords] 为现有托管记录（[{id, content}]），模型只允许引用这些 id。
  /// 原始输出交给 AutoMemoryOp.parseList 解析，本方法不做解析。
  Future<CompletionResult> generatePlotMemoryRecords({
    required ApiModel model,
    required List<Map<String, String>> historyMessages,
    required List<Map<String, String>> existingRecords,
    UsageCallback? onUsage,
  }) {
    return LLMService._fetchWithKimiFallback(
      model: model,
      onUsage: onUsage,
      messages: [
        ...historyMessages,
        {'role': 'user', 'content': buildPlotMemoryInstruction(existingRecords)},
      ],
      maxTokens: 600,
      initialTemperature: 0.3,
    );
  }

  /// 组装剧情记录指令（纯函数，便于单测）：含现有记录的 id 与内容，
  /// 并给出 JSON 操作数组的输出格式与约束。
  String buildPlotMemoryInstruction(
      List<Map<String, String>> existingRecords) {
    final recordsText = existingRecords.isEmpty
        ? '（暂无剧情记录）'
        : existingRecords
            .map((r) => '- id=${r['id']}：${r['content']}')
            .join('\n');
    return '【系统指令】你是剧情记录员，不是聊天角色。'
        '请根据下方最近的对话记录，维护该角色的「剧情记录」列表'
        '（长期记忆里的剧情推进要点）。\n'
        '现有剧情记录（只允许引用这些 id）：\n$recordsText\n\n'
        '输出要求：\n'
        '1. 只输出一个 JSON 操作数组，每项只能是以下三种之一：\n'
        '   {"op":"add","content":"新记录"}\n'
        '   {"op":"update","id":"现有id","content":"修改后的记录"}\n'
        '   {"op":"delete","id":"现有id"}\n'
        '2. 每条记录是一两句精炼的剧情推进要点（不超过 60 字），'
        '只记录已发生的事实、约定、关系变化、关键物品与线索，不要记录琐碎日常。\n'
        '3. 新剧情与现有记录重复或已覆盖旧记录时，用 update 合并改写，不要重复 add；'
        '已解决或过时的记录用 delete 删除。\n'
        '4. 禁止编造 id；没有需要记录的变化时输出 []。\n'
        '5. 不要输出任何解释、Markdown 代码块或其他文字。\n'
        '示例：[{"op":"add","content":"与林澈约定明晚在旧码头交接账本"}]';
  }

  /// 发送图片消息：以 OpenAI 兼容的视觉消息格式，把用户选择的图片
  /// （转 base64 data URL）连同输出指令作为最后一条 user 消息发给模型，
  /// 让角色"看到"图片后按 JSON 数组格式回复。
  ///
  /// [historyMessages] 为最近的文本对话历史（不含本图片），
  /// [outputInstruction] 复用普通文本的格式强指令。
  /// 图片读取失败时抛出 [LLMException]（可读提示）。
  Future<ProactiveResult> generateVisionReply({
    required ApiModel model,
    required String systemPrompt,
    required List<Map<String, Object>> historyMessages,
    required String imagePath,
    required String outputInstruction,
    bool roleplayMode = false,
    bool isGeneralAgent = false,
    UsageCallback? onUsage,
    ChatAdvancedOptions? advancedOptions,
  }) async {
    String base64;
    try {
      final bytes = await File(imagePath).readAsBytes();
      base64 = base64Encode(bytes);
    } catch (_) {
      throw const LLMException('无法读取图片，请重新选择图片后重试');
    }
    final completion = await LLMService._fetchWithKimiFallback(
      model: model,
      onUsage: onUsage,
      messages: [
        if (!isGeneralAgent || systemPrompt.trim().isNotEmpty)
          {'role': 'system', 'content': systemPrompt},
        ...historyMessages,
        {
          'role': 'user',
          'content': [
            if (!isGeneralAgent && outputInstruction.trim().isNotEmpty)
              {'type': 'text', 'text': outputInstruction.trim()},
            {
              'type': 'image_url',
              'image_url': {
                'url': 'data:${_imageMime(imagePath)};base64,$base64',
              },
            },
          ],
        },
      ],
      maxTokens: 1024,
      advancedOptions: advancedOptions,
    );
    final raw = completion.content;
    debugPrint('[LLMService] 模型原始响应: $raw');
    final parsed =
        isGeneralAgent
            ? [raw]
            : roleplayMode
                ? LLMService.parseRoleplayMessage(raw)
                : LLMService.parseMessages(raw);
    final result = advancedOptions?.cleanReplies(parsed) ?? parsed;
    debugPrint('[LLMService] 解析结果(${result.length}条): $result');
    return ProactiveResult(
      result,
      completion.usage,
      reasoningContent: completion.reasoningContent,
      reasoningDurationMs: completion.reasoningDurationMs,
    );
  }

  /// 按文件扩展名推断图片 MIME（OpenAI 视觉格式要求 data URL 带类型）
String _imageMime(String path) {
    final ext = path.split('.').last.toLowerCase();
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      default:
        return 'image/jpeg';
    }
  }

  /// OpenAI 兼容 SSE 流式补全，仅语C正文使用，同时透传流式 usage。
Stream<StreamCompletionChunk> streamCompletion({
  required ApiModel model,
  required List<Map<String, Object>> messages,
  int maxTokens = 1024,
  double temperature = 0.9,
  UsageCallback? onUsage,
  ChatAdvancedOptions? advancedOptions,
}) async* {
  if (model.modelName.isEmpty) {
    throw const LLMException('所选模型未填写模型名称，请到「API 设置」中检查');
  }
  if (model.apiKey.isEmpty) {
    throw const LLMException('所选模型未配置 API Key，请到「API 设置」中填写');
  }
  final url = LLMService.completionUrl(model);
  final client = HttpClient();
  var accumulatedUsage = const ChatUsage();
  try {
    final request = await client
        .postUrl(Uri.parse(url))
        .timeout(const Duration(seconds: 20));
    request.headers
        .set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    request.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
    LLMService._applyAuthHeaders(request, model);
    request.add(utf8.encode(jsonEncode(LLMService.buildChatBody(
      model: model,
      messages: messages,
      temperature: temperature,
      maxTokens: maxTokens,
      stream: true,
      advancedOptions: advancedOptions,
    ))));
    final response =
        await request.close().timeout(LLMService._responseTimeout(model));
    if (response.statusCode != 200) {
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(LLMService._responseTimeout(model));
      throw LLMService._apiError(response.statusCode, body,
          apiKey: model.apiKey);
    }
    var receivedContent = false;
    await for (final line in response
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(LLMService._responseTimeout(model))) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data == '[DONE]') break;
      if (data.isEmpty) continue;
      final decoded = jsonDecode(data);
      if (decoded is Map && decoded['error'] != null) {
        throw LLMService._apiError(200, data, apiKey: model.apiKey);
      }
      final chunk =
          LLMService.parseStreamChunkFor(model.apiFormat, data);
      accumulatedUsage = accumulatedUsage.merge(chunk.usage);
      receivedContent = receivedContent || chunk.content.trim().isNotEmpty;
      if (chunk.content.isNotEmpty ||
          chunk.reasoning.isNotEmpty ||
          !chunk.usage.isEmpty) {
        yield StreamCompletionChunk(
          content: chunk.content,
          reasoning: chunk.reasoning,
          usage: accumulatedUsage,
        );
      }
    }
    if (!receivedContent) {
      throw const LLMException('模型流式响应未返回正文，可能是推理耗尽输出额度；请增加输出额度或改用非推理模型');
    }
  } finally {
    client.close(force: true);
    await LLMService._reportUsage(onUsage, accumulatedUsage);
  }
}

/// 解析单个 OpenAI 兼容 SSE data payload。
/// usage 通常出现在最后一条、且 choices 为空的事件。
