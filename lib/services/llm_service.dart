import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../models/chat_advanced_options.dart';
import '../models/sticker_pack.dart';
import '../providers/api_provider.dart';
import 'llm_model_registry.dart';

part 'llm_service_generate.dart';

/// 模型思考强度：映射到 reasoning_effort / enable_thinking（视模型支持情况）。
///
/// 兼容说明（OpenAI 兼容网关上常见）：
/// - 默认：不附加任何字段，用模型/网关默认（兼容性最好）
/// - 关闭：`enable_thinking: false`（Qwen / 混元 / 部分兼容层）
/// - 低/高/极高：`reasoning_effort`（OpenAI / DeepSeek / Kimi / GLM 等）+ `enable_thinking: true`
///   「极高」对应 `xhigh`（部分模型写为 max / ultrahigh，不支持时网关可能忽略或报错）
enum ModelThinkingLevel { off, low, defaultLevel, high, xhigh }

extension ModelThinkingLevelX on ModelThinkingLevel {
  String get displayName => switch (this) {
        ModelThinkingLevel.off => '关闭',
        ModelThinkingLevel.low => '低',
        ModelThinkingLevel.defaultLevel => '默认',
        ModelThinkingLevel.high => '高',
        ModelThinkingLevel.xhigh => '极高',
      };

  String get description => switch (this) {
        ModelThinkingLevel.off => '关闭深度思考，回复更快',
        ModelThinkingLevel.low => '少量思考，适合日常闲聊',
        ModelThinkingLevel.defaultLevel => '使用模型默认思考设置（推荐）',
        ModelThinkingLevel.high => '更深入思考，可能更慢、更耗 token',
        ModelThinkingLevel.xhigh => '极限思考（xhigh），最慢、最耗 token，部分模型不支持',
      };
}

/// 主动消息系统 - LLM 服务层
///
/// 封装 API 调用与响应容错解析：
/// - temperature 0.8~1.0，提升回复多样性
/// - 支持 response_format 强制 JSON 输出（模型不支持时解析兜底处理）
/// - 解析失败时优先正则提取数组，再退回默认兜底消息
class LLMService {
  static int? localContextLength(String modelName) =>
      LlmModelRegistry.localContextLength(modelName);

  static const String defaultBaseUrl = 'https://api.deepseek.com';
  static const List<String> _fallbackMessages = ['（网络开小差了，等下再聊）'];

  /// 当前思考强度（由聊天设置同步）；写入请求体的兼容字段。
  static ModelThinkingLevel thinkingLevel = ModelThinkingLevel.defaultLevel;

  /// Grok 通过名称或官方域名识别，按模型能力发送思考参数；其它兼容
  /// 网关保留既有字段。服务商不一定忽略未知字段，不能混发 Qwen 参数。
  static bool _isGrok(ApiModel model) =>
      model.modelName.trim().toLowerCase().split('/').last.startsWith('grok') ||
      Uri.tryParse(model.baseUrl.trim())?.host.toLowerCase() == 'api.x.ai';

  /// Only the official xAI host gets an implicit /v1; custom gateways keep
  /// their configured prefix and credentials are never redirected by name.
  static String apiBaseUrl(
      {String baseUrl = '',
      String modelName = '',
      String format = ApiFormat.openaiChat}) {
    var base = baseUrl.trim();
    if (base.isEmpty) {
      base = switch (format) {
        ApiFormat.anthropic => 'https://api.anthropic.com/v1',
        _ => modelName.trim().toLowerCase().split('/').last.startsWith('grok')
            ? 'https://api.x.ai/v1'
            : defaultBaseUrl,
      };
    }
    var uri = Uri.parse(base);
    var path = uri.path.replaceAll(RegExp(r'/+$'), '');
    // 兼容把完整接口地址填进 baseUrl 的情况：剥掉三种协议的末级路径
    for (final suffix in const [
      '/chat/completions',
      '/messages',
      '/responses'
    ]) {
      if (path.endsWith(suffix)) {
        path = path.substring(0, path.length - suffix.length);
      }
    }
    if (uri.host.toLowerCase() == 'api.x.ai' && path.isEmpty) path = '/v1';
    // Anthropic 官方接口固定在 /v1 前缀下，裸域名自动补全
    if (format == ApiFormat.anthropic &&
        uri.host.toLowerCase() == 'api.anthropic.com' &&
        path.isEmpty) {
      path = '/v1';
    }
    uri = uri.replace(path: path);
    return uri.toString();
  }

  /// 各兼容格式的对话接口地址（见 [ApiFormat]）。
  static String completionUrl(ApiModel model) {
    final uri = Uri.parse(apiBaseUrl(
        baseUrl: model.baseUrl,
        modelName: model.modelName,
        format: model.apiFormat));
    final suffix = switch (model.apiFormat) {
      ApiFormat.anthropic => '/messages',
      ApiFormat.openaiResponses => '/responses',
      _ => '/chat/completions',
    };
    return uri.replace(path: '${uri.path}$suffix').toString();
  }

  static int _outputLimit(ApiModel model, int requested) {
    final name = model.modelName.toLowerCase().split('/').last;
    final reasoning = _isGrok(model) &&
        !name.contains('non-reasoning') &&
        (name.startsWith('grok-4') || name.startsWith('grok-3-mini'));
    // xAI includes reasoning in max_tokens. The app's 16–1024 token budgets
    // can otherwise be exhausted before any answer is produced.
    return reasoning && requested < 4096 ? 4096 : requested;
  }

  static Duration _responseTimeout(ApiModel model) =>
      Duration(seconds: _isGrok(model) ? 180 : 60);

  static Map<String, Object> thinkingRequestFields(
      {ApiModel? model, ModelThinkingLevel? level}) {
    final selected = level ?? thinkingLevel;
    if (model != null && _isGrok(model)) {
      // Grok does not use Qwen's enable_thinking. Only Grok 3 mini exposes
      // low/high reasoning_effort; other Grok families use model defaults.
      if (!model.modelName
              .toLowerCase()
              .split('/')
              .last
              .startsWith('grok-3-mini') ||
          selected == ModelThinkingLevel.defaultLevel) {
        return const {};
      }
      return {
        'reasoning_effort': switch (selected) {
          ModelThinkingLevel.off || ModelThinkingLevel.low => 'low',
          _ => 'high',
        }
      };
    }
    switch (selected) {
      case ModelThinkingLevel.off:
        return const {'enable_thinking': false};
      case ModelThinkingLevel.low:
        return const {
          'enable_thinking': true,
          'reasoning_effort': 'low',
        };
      case ModelThinkingLevel.defaultLevel:
        return const {};
      case ModelThinkingLevel.high:
        return const {
          'enable_thinking': true,
          'reasoning_effort': 'high',
        };
      case ModelThinkingLevel.xhigh:
        // 部分模型/网关识别 xhigh；不支持时可能忽略或 400，可改回「默认」
        return const {
          'enable_thinking': true,
          'reasoning_effort': 'xhigh',
        };
    }
  }

  /// 按兼容格式设置鉴权请求头：
  /// Anthropic 用 x-api-key + 版本头，其余格式用 Bearer。
  static void _applyAuthHeaders(HttpClientRequest request, ApiModel model) {
    if (model.apiFormat == ApiFormat.anthropic) {
      request.headers.set('x-api-key', model.apiKey);
      request.headers.set('anthropic-version', '2023-06-01');
    } else {
      request.headers
          .set(HttpHeaders.authorizationHeader, 'Bearer ${model.apiKey}');
    }
  }

  /// 按模型的兼容格式构造请求体。
  ///
  /// [messages] 为 OpenAI 风格消息（content 可为字符串或多模态 part 数组
  /// [{type:text},{type:image_url}]），由本方法映射到目标协议报文：
  /// - openai-chat：原样透传（含思考兼容字段与 response_format）
  /// - anthropic：system 提到顶层，图片转 base64 image block，max_tokens 必填
  /// - openai-responses：system 转 instructions，文本/图片转 input_text/input_image
  ///
  /// [advancedOptions] 为「聊天设置 → 高级选项」中的采样参数：仅聊天回复
  /// 请求会传入；为 null 或字段为 null 时不写入对应报文键，保持原有行为。
  /// 各协议只写各自支持的采样字段：
  /// - Temperature / top_p：三种格式都支持
  /// - top_k：openai-chat 与 anthropic（部分兼容网关支持）
  /// - presence_penalty / frequency_penalty：仅 openai-chat
  static Map<String, Object> buildChatBody({
    required ApiModel model,
    required List<Map<String, Object>> messages,
    double? temperature = 0.9,
    int maxTokens = 512,
    bool jsonMode = false,
    bool stream = false,
    ModelThinkingLevel? thinkingOverride,
    ChatAdvancedOptions? advancedOptions,
  }) {
    // 传入高级选项时以其中的 temperature 为准（null 表示明确不发送该字段）；
    // 未传入时沿用调用方给的 temperature，保持压缩 / 朋友圈等辅助请求不变。
    final effectiveTemperature = advancedOptions == null
        ? temperature
        : advancedOptions.temperature;
    final topP = advancedOptions?.topP;
    final topK = advancedOptions?.topK;
    final presencePenalty = advancedOptions?.presencePenalty;
    final frequencyPenalty = advancedOptions?.frequencyPenalty;
    switch (model.apiFormat) {
      case ApiFormat.anthropic:
        final systemParts = <String>[];
        final converted = <Map<String, Object>>[];
        for (final m in messages) {
          final role = m['role']?.toString() ?? 'user';
          if (role == 'system') {
            systemParts.add(_contentToPlainText(m['content']));
            continue;
          }
          converted.add({
            'role': role == 'assistant' ? 'assistant' : 'user',
            'content': _toAnthropicContent(m['content']),
          });
        }
        final system = systemParts.join('\n\n').trim();
        return {
          'model': model.modelName,
          if (system.isNotEmpty) 'system': system,
          'messages': converted,
          'max_tokens': _outputLimit(model, maxTokens),
          if (effectiveTemperature != null) 'temperature': effectiveTemperature,
          if (topP != null) 'top_p': topP,
          if (topK != null) 'top_k': topK,
          if (stream) 'stream': true,
        };
      case ApiFormat.openaiResponses:
        final instructionParts = <String>[];
        final input = <Map<String, Object>>[];
        for (final m in messages) {
          final role = m['role']?.toString() ?? 'user';
          if (role == 'system') {
            instructionParts.add(_contentToPlainText(m['content']));
            continue;
          }
          input.add({
            'role': role == 'assistant' ? 'assistant' : 'user',
            'content': _toResponsesContent(m['content']),
          });
        }
        final instructions = instructionParts.join('\n\n').trim();
        return {
          'model': model.modelName,
          if (instructions.isNotEmpty) 'instructions': instructions,
          'input': input,
          'max_output_tokens': _outputLimit(model, maxTokens),
          if (effectiveTemperature != null) 'temperature': effectiveTemperature,
          if (topP != null) 'top_p': topP,
          if (jsonMode)
            'text': {
              'format': {'type': 'json_object'}
            },
          if (stream) 'stream': true,
        };
      case ApiFormat.openaiChat:
      default:
        return {
          'model': model.modelName,
          'messages': messages,
          'stream': stream,
          if (stream) 'stream_options': {'include_usage': true},
          'max_tokens': _outputLimit(model, maxTokens),
          if (effectiveTemperature != null) 'temperature': effectiveTemperature,
          if (topP != null) 'top_p': topP,
          if (topK != null) 'top_k': topK,
          if (presencePenalty != null) 'presence_penalty': presencePenalty,
          if (frequencyPenalty != null) 'frequency_penalty': frequencyPenalty,
          if (jsonMode) 'response_format': {'type': 'json_object'},
          ...thinkingRequestFields(model: model, level: thinkingOverride),
        };
    }
  }

  /// content（字符串或多模态 part 数组）→ 纯文本拼接。
  static String _contentToPlainText(Object? content) {
    if (content is String) return content;
    if (content is List) {
      final parts = <String>[];
      for (final p in content) {
        if (p is Map && p['type'] == 'text') {
          parts.add(p['text']?.toString() ?? '');
        }
      }
      return parts.join('\n');
    }
    return content?.toString() ?? '';
  }

  /// OpenAI 多模态 content → Anthropic content blocks。
  static Object _toAnthropicContent(Object? content) {
    if (content is! List) return content?.toString() ?? '';
    final blocks = <Map<String, Object>>[];
    for (final p in content) {
      if (p is! Map) continue;
      if (p['type'] == 'text') {
        blocks.add({'type': 'text', 'text': p['text']?.toString() ?? ''});
      } else if (p['type'] == 'image_url') {
        final url = _imagePartUrl(p);
        final source = _dataUrlToImageSource(url);
        if (source != null) blocks.add({'type': 'image', 'source': source});
      }
    }
    return blocks;
  }

  /// OpenAI 多模态 content → Responses input content parts。
  static Object _toResponsesContent(Object? content) {
    if (content is! List) return content?.toString() ?? '';
    final parts = <Map<String, Object>>[];
    for (final p in content) {
      if (p is! Map) continue;
      if (p['type'] == 'text') {
        parts.add({'type': 'input_text', 'text': p['text']?.toString() ?? ''});
      } else if (p['type'] == 'image_url') {
        final url = _imagePartUrl(p);
        if (url.isNotEmpty) {
          parts.add({'type': 'input_image', 'image_url': url});
        }
      }
    }
    return parts;
  }

  static String _imagePartUrl(Map part) {
    final image = part['image_url'];
    if (image is Map) return image['url']?.toString() ?? '';
    return image?.toString() ?? '';
  }

  /// data URL → Anthropic base64 图片 source；非 data URL（外链等）返回 null。
  static Map<String, Object>? _dataUrlToImageSource(String url) {
    final match = RegExp(r'^data:([^;]+);base64,(.*)', dotAll: true)
        .firstMatch(url.trim());
    if (match == null) return null;
    return {
      'type': 'base64',
      'media_type': match.group(1)!,
      'data': match.group(2)!,
    };
  }

  /// 会话压缩的 System Prompt：将较早的聊天记录压缩为一段摘要
  static const String kCompressSystemPrompt =
      '你是一个对话压缩助手。请将以下聊天记录压缩为一段简洁连贯的中文摘要，'
      '保留关键信息：用户的身份与偏好、对方（角色）的人设特征、重要话题与结论、未完成的事项。'
      '聊天记录中的每条消息可能带有说话人标记，请结合双方发言理解上下文。'
      '摘要不超过 600 字，直接输出摘要内容，不要任何前缀或解释。';

  /// 会话压缩：将较早的历史消息交给压缩模型生成一段摘要文本。
  ///
  /// [historyMessages] 为待压缩的 user/assistant 消息列表。
  /// 压缩失败（网络/API 异常）时抛出 [LLMException] 等异常，由调用方决定是否忽略。
  static Future<String> compressHistory({
    required ApiModel model,
    required List<Map<String, String>> historyMessages,
    UsageCallback? onUsage,
  }) async {
    final result = await fetchCompletion(
      model: model,
      messages: [
        {'role': 'system', 'content': kCompressSystemPrompt},
        ...historyMessages,
      ],
      temperature: 0.3,
      maxTokens: 800,
      onUsage: onUsage,
    );
    return result.content.trim();
  }

  /// API 调用异常（无 Key / 网络 / 非 200 等），带可读提示信息
  static String describeException(Object error) {
    if (error is LLMException) return error.message;
    if (error is TimeoutException) return '请求超时，请检查网络后重试';
    if (error is SocketException || error is HandshakeException) {
      return '网络连接失败，请检查网络与 API 地址';
    }
    return '请求出错：$error';
  }

  /// 聊天会话专用请求：kimi 模型（模型请求名含 kimi，忽略大小写）
  /// 首次请求尝试失败（网络/API 异常）时，第二次把 temperature 改为 1
  /// 再尝试一次（kimi 部分版本对默认温度偶发拒绝/报错），其余模型直接抛错。
  static Future<CompletionResult> _fetchWithKimiFallback({
    required ApiModel model,
    required List<Map<String, Object>> messages,
    required int maxTokens,
    double initialTemperature = 0.9,
    UsageCallback? onUsage,
    ChatAdvancedOptions? advancedOptions,
  }) async {
    var accumulatedUsage = const ChatUsage();
    Future<void> recordUsage(ChatUsage usage) async {
      accumulatedUsage = accumulatedUsage.add(usage);
      await _reportUsage(onUsage, usage);
    }

    CompletionResult result;
    try {
      result = await fetchCompletion(
        model: model,
        messages: messages,
        temperature: initialTemperature,
        maxTokens: maxTokens,
        onUsage: recordUsage,
        advancedOptions: advancedOptions,
      );
    } catch (_) {
      if (!model.modelName.toLowerCase().contains('kimi')) rethrow;
      debugPrint('[LLMService] ${model.modelName} 首次请求失败，'
          '改用 temperature=1 再次尝试');
      result = await fetchCompletion(
        model: model,
        messages: messages,
        temperature: 1.0,
        maxTokens: maxTokens,
        onUsage: recordUsage,
        advancedOptions: advancedOptions?.copyWith(temperature: 1.0),
      );
    }
    return CompletionResult(
      result.content,
      accumulatedUsage,
      reasoningContent: result.reasoningContent,
      reasoningDurationMs: result.reasoningDurationMs,
      finishReason: result.finishReason,
    );
  }

  static Future<void> _reportUsage(
      UsageCallback? callback, ChatUsage usage) async {
    if (callback == null || usage.isEmpty) return;
    try {
      await callback(usage);
    } catch (error) {
      debugPrint('[LLMService] Usage recording failed: $error');
    }
  }

  /// 请求"角色主动发消息/回复"，返回解析后的消息数组（可能为空数组）。
  ///
  /// [historyMessages] 为最近的对话历史（user/assistant 交替），
  /// [outputInstruction] 为"输出格式"强指令，作为最后一条 user 消息追加，
  /// 让模型针对用户的消息分条回复且遵守 JSON 数组格式。
  /// 不使用 response_format 强制 JSON（DeepSeek json_object 模式官方承认
  /// 有概率返回空 content），改为 prompt 约束 + [parseMessages] 容错解析。
  /// API 层失败时抛出 [LLMException]；响应解析失败时返回兜底消息。
  static StreamCompletionChunk parseStreamChunk(String data) {
    try {
      final decoded = jsonDecode(data) as Map<String, dynamic>;
      final choices = decoded['choices'] as List<dynamic>? ?? const [];
      final delta = choices.isEmpty
          ? null
          : (choices.first as Map<String, dynamic>)['delta']
              as Map<String, dynamic>?;
      final reasoning = (_extractReasoning(delta) ??
              _extractReasoning(choices.isEmpty
                  ? null
                  : (choices.first as Map<String, dynamic>)['message']
                      as Map<String, dynamic>?) ??
              _extractReasoning(decoded) ??
              '')
          .trim();
      return StreamCompletionChunk(
        content: delta?['content'] as String? ?? '',
        usage: _parseUsage(decoded),
        reasoning: reasoning,
      );
    } catch (_) {
      return const StreamCompletionChunk();
    }
  }

  /// 按兼容格式解析一条 SSE data（流式输出），见 [ApiFormat]。
  static StreamCompletionChunk parseStreamChunkFor(String format, String data) {
    switch (format) {
      case ApiFormat.anthropic:
        return _parseAnthropicStreamEvent(data);
      case ApiFormat.openaiResponses:
        return _parseResponsesStreamEvent(data);
      default:
        return parseStreamChunk(data);
    }
  }

  /// Anthropic Messages 流式事件：message_start（用量）/
  /// content_block_delta（text_delta 正文、thinking_delta 思考）/
  /// message_delta（增量用量与停止原因）。
  static StreamCompletionChunk _parseAnthropicStreamEvent(String data) {
    try {
      final decoded = jsonDecode(data) as Map<String, dynamic>;
      final type = decoded['type']?.toString() ?? '';
      switch (type) {
        case 'message_start':
          final message = decoded['message'];
          return StreamCompletionChunk(
            usage: message is Map<String, dynamic>
                ? _parseUsage(message, anthropic: true)
                : const ChatUsage(),
          );
        case 'content_block_delta':
          final delta = decoded['delta'];
          if (delta is Map<String, dynamic>) {
            if (delta['type'] == 'thinking_delta') {
              return StreamCompletionChunk(
                  reasoning: delta['thinking']?.toString() ?? '');
            }
            return StreamCompletionChunk(
                content: delta['text']?.toString() ?? '');
          }
          return const StreamCompletionChunk();
        case 'message_delta':
          return StreamCompletionChunk(
            usage: _parseUsage(decoded, anthropic: true),
          );
        default:
          return const StreamCompletionChunk();
      }
    } catch (_) {
      return const StreamCompletionChunk();
    }
  }

  /// OpenAI Responses 流式事件：response.output_text.delta（正文）/
  /// response.reasoning_*_delta（思考）/ response.completed（用量）。
  static StreamCompletionChunk _parseResponsesStreamEvent(String data) {
    try {
      final decoded = jsonDecode(data) as Map<String, dynamic>;
      final type = decoded['type']?.toString() ?? '';
      switch (type) {
        case 'response.output_text.delta':
          return StreamCompletionChunk(
              content: decoded['delta']?.toString() ?? '');
        case 'response.reasoning_text.delta':
        case 'response.reasoning_summary_text.delta':
          return StreamCompletionChunk(
              reasoning: decoded['delta']?.toString() ?? '');
        case 'response.completed':
        case 'response.incomplete':
          final response = decoded['response'];
          return StreamCompletionChunk(
            usage: response is Map<String, dynamic>
                ? _parseUsage(response)
                : const ChatUsage(),
          );
        default:
          return const StreamCompletionChunk();
      }
    } catch (_) {
      return const StreamCompletionChunk();
    }
  }

  /// 从 message/delta 中提取思考过程（DeepSeek reasoning_content，部分网关 reasoning / thinking）。
  /// 取第一个非空字符串，避免空串字段挡住其它真实思考字段。
  static String? _extractReasoning(Map<String, dynamic>? map) {
    if (map == null) return null;
    for (final key in const [
      'reasoning_content',
      'reasoning',
      'thinking',
      'thought',
    ]) {
      final v = map[key];
      if (v is String && v.isNotEmpty) return v;
    }
    return null;
  }

  /// 失败抛出 [LLMException]。
  ///
  /// [messages] 的 content 既可以是字符串（普通文本消息），
  /// 也可以是 OpenAI 兼容的多模态 part 数组（[{type:text},{type:image_url}]），
  /// 由 jsonEncode 直接序列化。
  static Future<CompletionResult> fetchCompletion({
    required ApiModel model,
    required List<Map<String, Object>> messages,
    // null 表示不发送 temperature 字段（部分模型不支持自定义 temperature，
    // 让模型使用自身默认值），从第 5 次朋友圈互动重试起使用
    double? temperature = 0.9,
    int maxTokens = 512,
    bool jsonMode = false,
    UsageCallback? onUsage,
    ChatAdvancedOptions? advancedOptions,
  }) async {
    if (model.modelName.isEmpty) {
      throw const LLMException('所选模型未填写模型名称，请到「API 设置」中检查');
    }
    if (model.apiKey.isEmpty) {
      throw const LLMException('所选模型未配置 API Key，请到「API 设置」中填写');
    }

    // 拼接请求地址：baseUrl 留空使用官方地址，兼容结尾 /v1 或 /chat/completions
    final url = completionUrl(model);

    // 部分模型（快速/推理模型）偶发返回 HTTP 200 但 content 为空，
    // 重发一次请求让模型重新生成，显著降低"API 返回内容为空"的出现频率。
    var accumulatedUsage = const ChatUsage();
    for (var attempt = 0; attempt < 2; attempt++) {
      final result = await _requestOnce(
        url: url,
        model: model,
        messages: messages,
        temperature: temperature,
        maxTokens: maxTokens,
        jsonMode: jsonMode,
        advancedOptions: advancedOptions,
      );
      accumulatedUsage = accumulatedUsage.add(result.usage);
      await _reportUsage(onUsage, result.usage);
      if (result.content.trim().isNotEmpty) {
        return CompletionResult(
          result.content,
          accumulatedUsage,
          reasoningContent: result.reasoningContent,
          reasoningDurationMs: result.reasoningDurationMs,
          finishReason: result.finishReason,
        );
      }
      if (result.finishReason == 'length') {
        throw const LLMException('模型已达到输出额度但未生成正文，推理可能耗尽了额度；可改用非推理模型');
      }
      debugPrint('[LLMService] 第 ${attempt + 1} 次响应 content 为空，自动重试');
    }
    throw const LLMException('API 返回内容为空，已自动重试一次仍无结果，请稍后重试或检查模型设置');
  }

  /// 发起一次对话补全请求，返回回复内容与真实 token 用量。
  /// 请求体按模型兼容格式构造，响应容错解析三种报文。
  /// 非 200 状态码或网络异常时抛出 [LLMException]。
  static Future<CompletionResult> _requestOnce({
    required String url,
    required ApiModel model,
    required List<Map<String, Object>> messages,
    required double? temperature,
    required int maxTokens,
    required bool jsonMode,
    ChatAdvancedOptions? advancedOptions,
  }) async {
    final client = HttpClient();
    final stopwatch = Stopwatch()..start();
    try {
      final request = await client
          .postUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      request.headers.set(
          HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      _applyAuthHeaders(request, model);
      request.add(utf8.encode(jsonEncode(buildChatBody(
        model: model,
        messages: messages,
        temperature: temperature,
        maxTokens: maxTokens,
        jsonMode: jsonMode,
        advancedOptions: advancedOptions,
      ))));

      final response = await request.close().timeout(_responseTimeout(model));
      // 响应头到达后，正文读取同样设置超时，
      // 避免网关慢速传输时界面一直卡在"正在输入"
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_responseTimeout(model));
      stopwatch.stop();

      if (response.statusCode == 200) {
        final reply = parseChatReply(body);
        final usage = _parseUsage(jsonDecode(body) as Map<String, dynamic>,
            anthropic: model.apiFormat == ApiFormat.anthropic);
        final reasoning = reply.reasoning;
        final reasoningTokens =
            usage.reasoningTokens ?? estimateReasoningTokens(reasoning);
        // 有思考正文，或网关返回了思考 token 时记录时长；
        // 否则不把纯正文耗时误标成思考
        final hasThinking = reasoning.trim().isNotEmpty || reasoningTokens > 0;
        final durationMs = hasThinking ? stopwatch.elapsedMilliseconds : null;
        return CompletionResult(
          reply.content,
          usage,
          reasoningContent: reasoning,
          reasoningDurationMs: durationMs,
          finishReason: reply.finishReason,
        );
      }

      // 非 200：尽量解析官方错误信息 {"error":{"message":...}}
      throw _apiError(response.statusCode, body, apiKey: model.apiKey);
    } finally {
      stopwatch.stop();
      client.close(force: true);
    }
  }

  static LLMException _apiError(int status, String body, {String apiKey = ''}) {
    var detail = body.trim();
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final error = decoded['error'];
        detail = (error is Map ? error['message'] ?? error['code'] : error)
                ?.toString() ??
            decoded['message']?.toString() ??
            detail;
      }
    } catch (_) {}
    if (apiKey.isNotEmpty) detail = detail.replaceAll(apiKey, '[已隐藏密钥]');
    detail = detail.replaceAll(
        RegExp(r'Bearer\s+[^\s"<>]+', caseSensitive: false), 'Bearer [已隐藏]');
    if (detail.length > 600) detail = '${detail.substring(0, 600)}…';
    final hint = switch (status) {
      400 || 422 => '请求参数被服务端拒绝',
      401 => '鉴权失败',
      403 => '访问被拒绝，请检查账户权限、额度或地区限制',
      404 => 'API 地址或模型不存在',
      429 => '请求限流或账户额度不足',
      >= 500 => '模型服务端异常',
      _ => 'API 请求失败',
    };
    return LLMException(
        '$hint（HTTP $status）${detail.isEmpty ? '' : '：$detail'}');
  }

  /// 功能检测：测试当前模型是否支持图片（多模态）发送。
  ///
  /// 以 OpenAI 兼容的视觉消息格式发送一张**纯红色**测试图片，
  /// 并引导模型回答"图片是什么颜色"：
  /// - 回复中出现颜色词 → 模型确实看到了图片 → 支持图片
  /// - 回复明确表示「看不到/不支持」→ 不支持
  /// - HTTP 非 200（API 拒绝图片内容等）→ 不支持
  /// - 200 但回复无法判定（部分非视觉模型会忽略图片直接回复）→ 按 200 放行
  /// 网络/鉴权等异常向上抛出（LLMException / SocketException），由调用方提示。
  ///
  /// 注意：不能用 1x1 透明/空白图做测试——它对视觉模型同样没有可识别
  /// 内容，诚实的视觉模型会回答"看不到内容"，导致误判为不支持视觉。
  static Future<bool> testImageSupport(ApiModel model) async {
    if (model.modelName.isEmpty) {
      throw const LLMException('所选模型未填写模型名称，请到「API 设置」中检查');
    }
    if (model.apiKey.isEmpty) {
      throw const LLMException('所选模型未配置 API Key，请到「API 设置」中填写');
    }

    final url = completionUrl(model);

    // 16x16 纯红色 PNG（有明确视觉内容的小测试图）。
    // 不能用 1x1 透明图：透明/空白图对任何模型都没有可识别内容，
    // 视觉模型会如实回答"看不到内容"，从而被误判为不支持视觉。
    // 改用纯色图后，视觉模型能明确回答出"红色"，非视觉模型则无法回答。
    const tinyPngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAAdSURBVDhPY/jPwPCfEsyALkAqHjVg1IBRAwaLAQAwxP4Q7zYsrwAAAABJRU5ErkJggg==';

    final client = HttpClient();
    try {
      final request = await client
          .postUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      request.headers.set(
          HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      _applyAuthHeaders(request, model);
      request.add(utf8.encode(jsonEncode(buildChatBody(
        model: model,
        messages: [
          {
            'role': 'user',
            'content': [
              {
                'type': 'text',
                'text': '这是功能检测。我发送的这张图片是什么颜色？'
                    '如果你能看到图片，请只回复颜色名称（例如：红色）。'
                    '如果你看不到图片，请只回复：不能。',
              },
              {
                'type': 'image_url',
                'image_url': {'url': 'data:image/png;base64,$tinyPngBase64'},
              },
            ],
          },
        ],
        temperature: 0,
        maxTokens: 16,
        // 部分百炼模型（qwen3.7-plus 等）默认开启思考，回复可能只有
        // reasoning_content 而 content 为空，无法据此判断是否看到图片，
        // 检测时显式关闭思考，让模型直接回答颜色。
        thinkingOverride: ModelThinkingLevel.off,
      ))));

      final response = await request.close().timeout(_responseTimeout(model));
      final body = await response.transform(utf8.decoder).join();
      debugPrint('[LLMService] 图片功能检测 HTTP ${response.statusCode}');
      if (response.statusCode != 200) {
        if (response.statusCode == 400 || response.statusCode == 422) {
          return false;
        }
        throw _apiError(response.statusCode, body, apiKey: model.apiKey);
      }

      // HTTP 200：结合回复内容判定，避免「模型忽略图片直接回文本」的假阳性
      final reply = _extractReplyText(body);
      if (reply != null) return _judgeVisionByReply(reply) ?? true;
      return true;
    } finally {
      client.close(force: true);
    }
  }

  /// 让视觉模型识别一张表情包的语义，生成检索可用的描述、关键词与情绪标签。
  ///
  /// 使用 OpenAI 兼容的视觉消息格式（与 [testImageSupport] 一致）发送图片，
  /// 要求模型只输出 JSON。失败（网络/解析）时返回 null，不抛异常。
  static Future<StickerAutoTags?> generateStickerAutoTags(
    ApiModel model,
    String imagePath,
  ) async {
    if (model.modelName.isEmpty || model.apiKey.isEmpty) return null;
    final List<int> bytes;
    try {
      bytes = await File(imagePath).readAsBytes();
    } catch (_) {
      return null;
    }
    if (bytes.isEmpty) return null;

    final url = completionUrl(model);

    final client = HttpClient();
    try {
      final request = await client
          .postUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      request.headers.set(
          HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      _applyAuthHeaders(request, model);
      request.add(utf8.encode(jsonEncode(buildChatBody(
        model: model,
        messages: [
          {
            'role': 'user',
            'content': [
              {
                'type': 'text',
                'text': '这是一张表情包图片。请用中文给出它的画面描述（不超过40字）、'
                    '3~5个可用于检索的关键词、2~4个情绪标签。'
                    '只输出一个 JSON 对象，不要任何解释或 Markdown：'
                    '{"description":"...","keywords":["..."],"emotion_tags":["..."]}',
              },
              {
                'type': 'image_url',
                'image_url': {
                  'url':
                      'data:${_imageMime(imagePath)};base64,${base64Encode(bytes)}',
                },
              },
            ],
          },
        ],
        temperature: 0.3,
        maxTokens: 300,
      ))));

      final response = await request.close().timeout(_responseTimeout(model));
      if (response.statusCode != 200) return null;
      final body = await response.transform(utf8.decoder).join();
      return _parseStickerAutoTags(body);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 从模型回复中解析 [StickerAutoTags]；解析失败返回 null。
  static StickerAutoTags? _parseStickerAutoTags(String body) {
    final reply = _extractReplyText(body);
    if (reply == null) return null;
    final match = RegExp(r'\{.*\}', dotAll: true).firstMatch(reply);
    if (match == null) return null;
    try {
      final json = jsonDecode(match.group(0)!) as Map<String, dynamic>;
      List<String> toTags(dynamic raw) {
        if (raw is! List) return const [];
        return raw
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }

      return StickerAutoTags(
        description: (json['description'] as String? ?? '').trim(),
        keywords: toTags(json['keywords']),
        emotionTags: toTags(json['emotion_tags']),
      );
    } catch (_) {
      return null;
    }
  }

  /// 从响应中提取回复文本（容错兼容三种格式）。
  static String? _extractReplyText(String body) {
    final reply = parseChatReply(body);
    return reply.content.isEmpty ? null : reply.content;
  }

  /// 解析对话补全响应正文（容错兼容三种格式，网关混用报文也能解析）：
  /// - OpenAI Chat：choices[0].message.content
  /// - Anthropic：content blocks（text 拼接，thinking 记入思考）
  /// - OpenAI Responses：output 数组（message 的 output_text 拼接，
  ///   reasoning 摘要记入思考）
  /// 停止原因统一映射为 OpenAI 口径（max_tokens / incomplete → length）。
  static ChatReplyBody parseChatReply(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return const ChatReplyBody();

      // 1. OpenAI Chat Completions
      final choices = decoded['choices'] as List<dynamic>? ?? const [];
      if (choices.isNotEmpty) {
        final first = choices.first as Map<String, dynamic>;
        final message = first['message'] as Map<String, dynamic>?;
        return ChatReplyBody(
          content: message?['content'] as String? ?? '',
          reasoning: (_extractReasoning(message) ??
                  _extractReasoning(first) ??
                  _extractReasoning(decoded) ??
                  '')
              .trim(),
          finishReason: first['finish_reason'] as String?,
        );
      }

      // 2. Anthropic Messages
      final blocks = decoded['content'];
      if (blocks is List) {
        final texts = <String>[];
        final thinks = <String>[];
        for (final b in blocks) {
          if (b is! Map) continue;
          final type = b['type'];
          if (type == 'text') texts.add(b['text']?.toString() ?? '');
          if (type == 'thinking') thinks.add(b['thinking']?.toString() ?? '');
        }
        final stop = decoded['stop_reason'] as String?;
        return ChatReplyBody(
          content: texts.join(),
          reasoning: thinks.join().trim(),
          finishReason: stop == 'max_tokens' ? 'length' : stop,
        );
      }

      // 3. OpenAI Responses
      final output = decoded['output'];
      if (output is List) {
        final texts = <String>[];
        final thinks = <String>[];
        for (final item in output) {
          if (item is! Map) continue;
          final type = item['type'];
          if (type == 'message') {
            final content = item['content'];
            if (content is List) {
              for (final c in content) {
                if (c is Map &&
                    (c['type'] == 'output_text' || c['type'] == 'text')) {
                  texts.add(c['text']?.toString() ?? '');
                }
              }
            }
          } else if (type == 'reasoning') {
            final summary = item['summary'];
            if (summary is List) {
              for (final s in summary) {
                if (s is Map) thinks.add(s['text']?.toString() ?? '');
              }
            }
          }
        }
        final status = decoded['status'] as String?;
        return ChatReplyBody(
          content: texts.join(),
          reasoning: thinks.join().trim(),
          finishReason: switch (status) {
            'incomplete' => 'length',
            'completed' => 'stop',
            _ => status,
          },
        );
      }
    } catch (_) {}
    return const ChatReplyBody();
  }

  /// 依据回复内容判定模型是否看到了图片。
  ///
  /// 判定策略（配合"问图片颜色"的检测提示词）：
  /// 1. 回复中出现颜色词 → 模型确实看到了图片内容 → 支持视觉；
  /// 2. 否则回复明确表示看不到/不支持 → 不支持；
  /// 3. 其余情况（模型忽略图片直接答文本等）返回 null 由调用方兜底放行。
  static bool? _judgeVisionByReply(String reply) {
    final t = reply.trim().toLowerCase();
    // 颜色词是强肯定信号：检测图是纯红色，模型答出颜色即证明看到了图片
    const colorPatterns = [
      '红',
      '橙',
      '黄',
      '绿',
      '蓝',
      '紫',
      '青',
      '粉',
      '白',
      '黑',
      '灰',
      '棕',
      '褐',
      'red',
      'orange',
      'yellow',
      'green',
      'blue',
      'purple',
      'pink',
      'white',
      'black',
      'gray',
      'grey',
      'brown',
      'cyan',
    ];
    for (final p in colorPatterns) {
      if (t.contains(p)) return true;
    }
    // 明确否定（优先于"能/看到"等泛化肯定词）
    const negativePatterns = [
      '不能',
      '看不到',
      '无法',
      '没有看到',
      '没看到',
      '无法识别',
      '不认识',
      '没有图片',
      'cannot see',
      "can't see",
      'can not see',
      'cannot',
      'no image',
    ];
    for (final p in negativePatterns) {
      if (t.contains(p)) return false;
    }
    // 明确肯定
    const positivePatterns = [
      '能看到',
      '可以看到',
      '看得见',
      '能',
      '看到',
      '可以',
      'yes',
      '能看见',
      '是',
    ];
    for (final p in positivePatterns) {
      if (t.contains(p)) return true;
    }
    return null;
  }

  /// 自动检测模型的上下文长度（token）。
  ///
  /// 采用「本地注册表优先 + API 探测兜底」的混合策略：
  /// 1. 本地硬编码注册表精确匹配模型名（即时、离线可用，主流模型无需联网）；
  /// 2. 未命中时按模型名家族启发式返回常见值；
  /// 3. 仍未命中才请求 `GET {base}/models` 探测（如 OpenRouter 的
  ///    `context_length`、部分供应商的 `context_window` / `max_model_len` /
  ///    `max_tokens`），接口不提供则返回 null，由调用方保留原值。
  static Future<int?> detectContextLength(ApiModel model) async {
    // 1. 本地注册表（精确匹配 + 家族启发式），离线可用、无需请求
    final local = LlmModelRegistry.localContextLength(model.modelName);
    if (local != null) return local;

    // 2. 请求 GET /models 探测（仅注册表未命中的模型）
    final base = Uri.parse(apiBaseUrl(
        baseUrl: model.baseUrl,
        modelName: model.modelName,
        format: model.apiFormat));
    final url = base.replace(path: '${base.path}/models').toString();

    final client = HttpClient();
    try {
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (model.apiKey.isNotEmpty) {
        request.headers
            .set(HttpHeaders.authorizationHeader, 'Bearer ${model.apiKey}');
      }
      final response =
          await request.close().timeout(const Duration(seconds: 30));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == 200) {
        final found = _parseContextFromModelsResponse(body, model.modelName);
        if (found != null) return found;
      } else {
        debugPrint(
            '[LLMService] /models 返回 HTTP ${response.statusCode}，无法确定上下文长度');
      }
    } catch (e) {
      debugPrint('[LLMService] 请求 /models 失败: $e，无法确定上下文长度');
    } finally {
      client.close(force: true);
    }
    return null;
  }

  /// 从 GET /models 的响应中解析与 [modelName] 匹配的模型上下文长度。
  /// 解析不到返回 null。
  static int? _parseContextFromModelsResponse(String body, String modelName) {
    try {
      final decoded = jsonDecode(body);
      final data = decoded is Map<String, dynamic> ? decoded['data'] : null;
      if (data is! List || data.isEmpty) return null;

      final target = modelName.toLowerCase();
      Map<String, dynamic>? best;
      var bestScore = -1;
      for (final item in data) {
        if (item is! Map<String, dynamic>) continue;
        final id = (item['id'] as String? ?? '').toLowerCase();
        // 匹配分：完全相等最高，其次是配置名是 id 的子串（兼容 OpenRouter 的 provider/model），再其次 id 是配置名的子串
        var score = -1;
        if (id.isNotEmpty && id == target) {
          score = 3;
        } else if (id.isNotEmpty && id.contains(target)) {
          score = 2;
        } else if (target.isNotEmpty && target.contains(id)) {
          score = 1;
        }
        if (score > bestScore) {
          bestScore = score;
          best = item;
        }
      }
      // 匹配到模型后从常见字段取值
      if (best != null && bestScore > 0) {
        final length = _readContextField(best);
        if (length != null) return length;
      }
      // 列表只有一个模型（部分供应商 /models 仅返回当前模型）且未匹配到时直接取该条
      if (data.length == 1 && data.first is Map<String, dynamic>) {
        final length = _readContextField(data.first as Map<String, dynamic>);
        if (length != null) return length;
      }
    } catch (_) {}
    return null;
  }

  /// 从单个模型条目中读取上下文长度字段
  static int? _readContextField(Map<String, dynamic> item) {
    for (final key in [
      'context_length',
      'context_window',
      'max_model_len',
      'max_tokens',
    ]) {
      final v = item[key];
      if (v is int && v > 0) return v;
      if (v is String) {
        final n = int.tryParse(v.trim());
        if (n != null && n > 0) return n;
      }
    }
    return null;
  }

  /// 本地硬编码模型上下文注册表（精确模型名 → 上下文长度 token）。
  ///
  /// 采用「API 探测 + 本地注册表」混合策略：本地注册表优先（即时、离线可用），
  /// 覆盖主流与常见第三方模型；未命中的模型再走 /models 接口探测与家族启发式。

  /// 获取 OpenAI 兼容服务商的可用模型 ID 列表（GET /models）。
  ///
  /// 请求失败或返回为空时抛出 [LLMException]（可读提示）。
  /// 返回结果仅含模型 ID，上下文长度需配合本地注册表 [localContextLength] 补全。
  static Future<List<String>> fetchAvailableModels({
    String baseUrl = '',
    String apiKey = '',
  }) async {
    final base = Uri.parse(apiBaseUrl(baseUrl: baseUrl));
    final url = base.replace(path: '${base.path}/models').toString();

    final client = HttpClient();
    try {
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (apiKey.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      }
      final response =
          await request.close().timeout(const Duration(seconds: 30));
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        throw _apiError(response.statusCode, body, apiKey: apiKey);
      }
      final ids = _parseModelList(body);
      if (ids.isEmpty) {
        throw const LLMException('接口未返回可用的模型列表');
      }
      return ids;
    } catch (e) {
      if (e is LLMException) rethrow;
      debugPrint('[LLMService] 请求 /models 失败: $e');
      throw LLMException(describeException(e));
    } finally {
      client.close(force: true);
    }
  }

  /// 从 GET /models 响应中解析模型 ID 列表，兼容多种返回格式：
  /// - OpenAI 标准格式：{"data": [{"id": "gpt-4o"}, ...]}
  /// - 部分服务商：{"models": [...]} 或纯数组 ["gpt-4o", ...]
  static List<String> _parseModelList(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final data = decoded['data'] ?? decoded['models'];
        if (data is List) {
          return data
              .map((e) =>
                  e is Map<String, dynamic> ? e['id'] as String? : e as String?)
              .whereType<String>()
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } else if (decoded is List) {
        return decoded
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } catch (_) {
      debugPrint('[LLMService] 解析 /models 响应失败: $body');
    }
    return const [];
  }

  /// 本地分词估算一段文本的 token 数（API 未返回 usage 字段时的备用方案）。
  ///
  /// 中文的实际 Token 切分比"两字一 Token"要碎得多：
  /// - 汉字 / 全角字符（中文标点、假名、CJK 扩展等）：1 字 ≈ 2 Token（保守估算，避免低估）
  /// - 其余字符（英文、数字、半角标点、空格、换行）：约 4 字符 ≈ 1 Token
  static int estimateTokens(String text) {
    if (text.isEmpty) return 0;
    var cjk = 0;
    var other = 0;
    for (final rune in text.runes) {
      if (_isCjkRune(rune)) {
        cjk++;
      } else {
        other++;
      }
    }
    return (cjk * 2 + other * 0.25).ceil();
  }

  /// 是否为汉字 / 全角类字符（按 Unicode 区段判断）
  static bool _isCjkRune(int r) =>
      (r >= 0x2E80 && r <= 0x9FFF) || // CJK 部首/扩展 A/统一表意文字、中文标点、假名
      (r >= 0xF900 && r <= 0xFAFF) || // CJK 兼容表意文字
      (r >= 0xFF00 && r <= 0xFFEF); // 全角字符与全角标点

  /// 从对话补全响应中解析 token 用量（usage 字段，可能缺失）。
  /// 单次调用总消耗 = prompt_tokens（系统提示词 + 软件提示词 + 历史 + 本次提问）
  ///               + completion_tokens（AI 思考过程 + 最终回复）。
  static ChatUsage _parseUsage(Map<String, dynamic> decoded,
      {bool anthropic = false}) {
    final usage = decoded['usage'];
    if (usage is! Map<String, dynamic>) return const ChatUsage();
    final details =
        usage['prompt_tokens_details'] ?? usage['input_tokens_details'];
    final cacheRead = _usageInt(usage['cache_read_input_tokens']) ??
        _usageInt(usage['prompt_cache_hit_tokens']) ??
        (details is Map ? _usageInt(details['cached_tokens']) : null);
    final cacheCreation = _usageInt(usage['cache_creation_input_tokens']);
    var prompt =
        _usageInt(usage['prompt_tokens']) ?? _usageInt(usage['input_tokens']);
    // Anthropic input_tokens excludes cache reads and cache writes. OpenAI's
    // prompt_tokens already includes its cached_tokens subset.
    if (anthropic &&
        (prompt != null || cacheRead != null || cacheCreation != null)) {
      prompt = (prompt ?? 0) + (cacheRead ?? 0) + (cacheCreation ?? 0);
    }
    final completion = _usageInt(usage['completion_tokens']) ??
        _usageInt(usage['output_tokens']);
    return ChatUsage(
      promptTokens: prompt,
      completionTokens: completion,
      totalTokens: _usageInt(usage['total_tokens']) ??
          ((prompt != null || completion != null)
              ? (prompt ?? 0) + (completion ?? 0)
              : null),
      reasoningTokens: parseReasoningTokens(usage),
      cacheReadTokens: cacheRead,
      cacheCreationTokens: cacheCreation,
    );
  }

  /// 从 usage 中解析思考 token（OpenAI: completion_tokens_details.reasoning_tokens，
  /// Responses: output_tokens_details.reasoning_tokens）。
  /// 字段缺失或无法解析时返回 null，由调用方按正文估算。
  static int? parseReasoningTokens(Map<String, dynamic> usage) {
    final details =
        usage['completion_tokens_details'] ?? usage['output_tokens_details'];
    if (details is Map<String, dynamic>) {
      return _usageInt(details['reasoning_tokens']);
    }
    return null;
  }

  /// 估算思考 token（网关未返回 reasoning_tokens 时使用）。
  static int estimateReasoningTokens(String reasoning) {
    if (reasoning.trim().isEmpty) return 0;
    // 与 ChatProvider 文本估算同口径：英文词 ≈ token，中文按字
    final en = RegExp(r'[A-Za-z0-9]+').allMatches(reasoning).length;
    final cjk = reasoning.runes.where((r) {
      return (r >= 0x2E80 && r <= 0x9FFF) || (r >= 0xF900 && r <= 0xFAFF);
    }).length;
    return en + cjk;
  }

  static int? _usageInt(dynamic v) {
    final parsed = switch (v) {
      int value => value,
      num value when value.isFinite => value.toInt(),
      String value => int.tryParse(value.trim()),
      _ => null,
    };
    return parsed != null && parsed >= 0 ? parsed : null;
  }

  /// 容错解析 LLM 返回的消息数组：
  /// 1. 直接 JSON.parse
  /// 2. 失败则用正则提取 `[...]` 片段再解析（LLM 偶尔带 ```json 标签或对象包裹）
  /// 3. 仍失败时：若原文是句人话（非 JSON），直接作为单条消息返回；否则用兜底消息
  static List<String> parseMessages(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      debugPrint('[LLMService] 响应为空，使用兜底消息');
      return List.of(_fallbackMessages);
    }

    // 1. 直接解析
    final direct = _tryParse(trimmed);
    if (direct != null) return direct;

    // 2. 正则提取 [...] 片段
    final match = RegExp(r'\[(.*?)\]', dotAll: true).firstMatch(trimmed);
    if (match != null) {
      final extracted = _tryParse(match.group(0)!);
      if (extracted != null) return extracted;
    }

    // 3. 模型未按 JSON 输出：清洗后按换行拆分为多条消息，避免"点击后完全无反应"。
    //    即使模型输出的是长段文本，也要展示出来，而不是直接退回兜底消息。
    final cleaned = _cleanSingleMessage(trimmed);
    var fallback = cleaned
        .split(RegExp(r'\r?\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    // 若整段是单条长文本（模型把多条消息拼成一段），再按中文/英文句读切分，
    // 尽量还原"分条"体验，而不是一整段糊在一条气泡里。
    if (fallback.length == 1 && fallback.first.length > 30) {
      fallback = fallback.first
          .split(RegExp(r'(?<=[。！？!?；;])'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (fallback.isNotEmpty) {
      return fallback;
    }

    debugPrint('[LLMService] 无法解析为 JSON 数组，原文：$trimmed');
    return List.of(_fallbackMessages);
  }

  /// 拆分语C正文与同一次模型回复携带的 4 个候选行动。
  static ({String content, List<String> choices}) parseRoleplayReply(
      String raw) {
    final match = RegExp(
      r'<<<CHOICES>>>\s*(.*?)\s*<<<END_CHOICES>>>',
      dotAll: true,
    ).firstMatch(raw);
    final body =
        match == null ? raw : raw.replaceRange(match.start, match.end, '');
    final choices =
        match == null ? const <String>[] : parseMessages(match.group(1)!);
    return (
      content: parseRoleplayMessage(body).first,
      choices: choices.take(4).toList(),
    );
  }

  /// 语C模式保留完整括号动作流，不按句号拆分，不强制 JSON 数组。
  static List<String> parseRoleplayMessage(String raw) {
    var text = raw
        .replaceAll(
            RegExp(r'<<<CHOICES>>>.*?<<<END_CHOICES>>>', dotAll: true), '')
        .trim();
    text = text.replaceAll(
        RegExp(r'^```(?:text|plain)?\s*', caseSensitive: false), '');
    text = text.replaceAll(RegExp(r'\s*```$'), '').trim();
    if (text.isEmpty) return List.of(_fallbackMessages);
    return [text];
  }

  /// 清洗单条文本消息：去掉 ```json 代码块包裹与首尾引号
  static String _cleanSingleMessage(String text) {
    var t =
        text.replaceAll(RegExp(r'```(json)?', caseSensitive: false), '').trim();
    if (t.startsWith('"') && t.endsWith('"') && t.length >= 2) {
      t = t.substring(1, t.length - 1);
    }
    return t.trim();
  }

  static List<String>? _tryParse(String text) {
    try {
      final decoded = jsonDecode(text);
      final rawList = decoded is List
          ? decoded
          : decoded is Map
              ? decoded['messages']
              : null;
      if (rawList is List) {
        final list = rawList
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        return list;
      }
    } catch (_) {
      // 解析失败，继续下一级兜底
    }
    return null;
  }
}

/// LLM 服务异常
class LLMException implements Exception {
  final String message;
  const LLMException(this.message);

  @override
  String toString() => message;
}

/// 一次对话补全响应的解析结果（正文 / 思考 / 停止原因），见 [LLMService.parseChatReply]。
class ChatReplyBody {
  final String content;
  final String reasoning;
  final String? finishReason;

  const ChatReplyBody({
    this.content = '',
    this.reasoning = '',
    this.finishReason,
  });
}

/// 流式补全中的一个事件：可能只有正文片段，也可能只带最后的 usage。
class StreamCompletionChunk {
  final String content;
  final ChatUsage usage;

  /// 思考过程增量（reasoning_content / reasoning）
  final String reasoning;

  const StreamCompletionChunk({
    this.content = '',
    this.usage = const ChatUsage(),
    this.reasoning = '',
  });

  bool get isEmpty => content.isEmpty && reasoning.isEmpty && usage.isEmpty;
}

/// 一次对话补全的 token 用量（来自 API 响应 usage 字段；字段缺失为 null）
/// Callback receives usage once per physical request, including discarded replies.
typedef UsageCallback = FutureOr<void> Function(ChatUsage usage);

class ChatUsage {
  final int? promptTokens; // 输入：系统提示词 + 软件提示词 + 历史上下文 + 本次提问
  final int? completionTokens; // 输出：AI 思考过程 + 最终回复
  final int? totalTokens; // prompt + completion

  /// 思考过程 token（通常已含在 completionTokens 内）。
  /// 优先取 API 的 completion_tokens_details.reasoning_tokens。
  final int? reasoningTokens;
  final int? cacheReadTokens;
  final int? cacheCreationTokens;

  const ChatUsage({
    this.promptTokens,
    this.completionTokens,
    this.totalTokens,
    this.reasoningTokens,
    this.cacheReadTokens,
    this.cacheCreationTokens,
  });

  /// Merge cumulative snapshots from the same request, preserving absent fields.
  ChatUsage merge(ChatUsage newer) {
    final prompt = newer.promptTokens ?? promptTokens;
    final completion = newer.completionTokens ?? completionTokens;
    return ChatUsage(
      promptTokens: prompt,
      completionTokens: completion,
      totalTokens: prompt != null && completion != null
          ? prompt + completion
          : newer.totalTokens ?? totalTokens,
      reasoningTokens: newer.reasoningTokens ?? reasoningTokens,
      cacheReadTokens: newer.cacheReadTokens ?? cacheReadTokens,
      cacheCreationTokens: newer.cacheCreationTokens ?? cacheCreationTokens,
    );
  }

  /// Add usage from separate physical requests, including automatic retries.
  ChatUsage add(ChatUsage other) => ChatUsage(
        promptTokens: _sum(promptTokens, other.promptTokens),
        completionTokens: _sum(completionTokens, other.completionTokens),
        totalTokens: _sum(totalTokens, other.totalTokens),
        reasoningTokens: _sum(reasoningTokens, other.reasoningTokens),
        cacheReadTokens: _sum(cacheReadTokens, other.cacheReadTokens),
        cacheCreationTokens:
            _sum(cacheCreationTokens, other.cacheCreationTokens),
      );

  static int? _sum(int? a, int? b) =>
      a == null && b == null ? null : (a ?? 0) + (b ?? 0);

  bool get isEmpty =>
      promptTokens == null &&
      completionTokens == null &&
      totalTokens == null &&
      reasoningTokens == null &&
      cacheReadTokens == null &&
      cacheCreationTokens == null;
}

/// 对话补全结果：回复内容 + 真实 token 用量 + 思考过程
class CompletionResult {
  final String content;
  final ChatUsage usage;
  final String? finishReason;

  /// 思考过程原文（可能为空）
  final String reasoningContent;

  /// 思考耗时（毫秒），无思考时为 null
  final int? reasoningDurationMs;

  const CompletionResult(
    this.content,
    this.usage, {
    this.reasoningContent = '',
    this.reasoningDurationMs,
    this.finishReason,
  });
}

/// 角色回复结果：解析出的消息列表 + 本次请求的 token 用量 + 思考过程
class ProactiveResult {
  final List<String> messages;
  final ChatUsage usage;
  final String reasoningContent;
  final int? reasoningDurationMs;

  const ProactiveResult(
    this.messages,
    this.usage, {
    this.reasoningContent = '',
    this.reasoningDurationMs,
  });
}
