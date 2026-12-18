/// 聊天高级选项：采样参数与 AI 回复正则清洗规则。
///
/// - 采样参数为 null 表示请求体不发送该字段，沿用模型 / 服务商的默认值。
/// - 清洗规则只作用于 AI 最终回复正文（私聊、图片回复、群聊、语C 流式回复）；
///   不修改思考过程、提示词、token 用量统计与用户消息。
class ChatAdvancedOptions {
  /// SharedPreferences 存储键（JSON 序列化）。
  static const String storageKey = 'chat_advanced_options_v1';

  static const double minTemperature = 0.0;
  static const double maxTemperature = 2.0;
  static const double defaultTemperature = 0.9;
  static const double minTopP = 0.0;
  static const double maxTopP = 1.0;
  static const int minTopK = 1;
  static const int maxTopK = 100000;
  static const double minPenalty = -2.0;
  static const double maxPenalty = 2.0;

  final double? temperature;
  final double? topP;
  final int? topK;
  final double? presencePenalty;
  final double? frequencyPenalty;

  /// 是否启用 AI 回复正则清洗。
  final bool cleanEnabled;

  /// 清洗正则表达式（与 JavaScript 正则语法一致；始终全局替换，^ $ 按行匹配）。
  final String cleanPattern;

  /// 命中内容的替换文本；默认空串表示删除命中内容。
  final String cleanReplacement;

  const ChatAdvancedOptions({
    this.temperature,
    this.topP,
    this.topK,
    this.presencePenalty,
    this.frequencyPenalty,
    this.cleanEnabled = false,
    this.cleanPattern = '',
    this.cleanReplacement = '',
  });

  /// 默认值：temperature 维持旧版聊天请求默认的 0.9，其余参数不发送。
  static const ChatAdvancedOptions defaults =
      ChatAdvancedOptions(temperature: defaultTemperature);

  static const Object _unset = Object();

  ChatAdvancedOptions copyWith({
    Object? temperature = _unset,
    Object? topP = _unset,
    Object? topK = _unset,
    Object? presencePenalty = _unset,
    Object? frequencyPenalty = _unset,
    bool? cleanEnabled,
    String? cleanPattern,
    String? cleanReplacement,
  }) {
    return ChatAdvancedOptions(
      temperature: identical(temperature, _unset)
          ? this.temperature
          : temperature as double?,
      topP: identical(topP, _unset) ? this.topP : topP as double?,
      topK: identical(topK, _unset) ? this.topK : topK as int?,
      presencePenalty: identical(presencePenalty, _unset)
          ? this.presencePenalty
          : presencePenalty as double?,
      frequencyPenalty: identical(frequencyPenalty, _unset)
          ? this.frequencyPenalty
          : frequencyPenalty as double?,
      cleanEnabled: cleanEnabled ?? this.cleanEnabled,
      cleanPattern: cleanPattern ?? this.cleanPattern,
      cleanReplacement: cleanReplacement ?? this.cleanReplacement,
    );
  }

  static bool isValidTemperature(double value) =>
      value.isFinite && value >= minTemperature && value <= maxTemperature;

  static bool isValidTopP(double value) =>
      value.isFinite && value >= minTopP && value <= maxTopP;

  static bool isValidTopK(int value) => value >= minTopK && value <= maxTopK;

  static bool isValidPenalty(double value) =>
      value.isFinite && value >= minPenalty && value <= maxPenalty;

  /// 是否自定义了任意采样参数。
  bool get hasCustomSampling =>
      temperature != defaultTemperature ||
      topP != null ||
      topK != null ||
      presencePenalty != null ||
      frequencyPenalty != null;

  /// 已自定义的采样参数数量（用于聊天设置页的摘要文案）。
  int get customSamplingCount => [
        temperature != defaultTemperature,
        topP != null,
        topK != null,
        presencePenalty != null,
        frequencyPenalty != null,
      ].where((custom) => custom).length;

  /// 校验正则表达式：空串（未设置）或合法时返回 null，否则返回错误说明。
  static String? validateCleanPattern(String pattern) {
    if (pattern.isEmpty) return null;
    try {
      RegExp(pattern, multiLine: true);
      return null;
    } on FormatException catch (error) {
      final message = error.message;
      return message.isEmpty ? '正则表达式无效' : '正则表达式无效：$message';
    }
  }

  /// 当前启用且可编译的清洗规则；未启用、为空或无效时返回 null。
  RegExp? get activeCleanRegExp {
    if (!cleanEnabled || cleanPattern.isEmpty) return null;
    try {
      return RegExp(cleanPattern, multiLine: true);
    } on FormatException {
      return null;
    }
  }

  /// 当前是否有会生效的清洗规则。
  bool get hasActiveCleanRule => activeCleanRegExp != null;

  /// 对单条 AI 回复正文执行清洗；未启用或规则无效时原样返回。
  String cleanReply(String text) {
    final regex = activeCleanRegExp;
    if (regex == null) return text;
    try {
      return text.replaceAll(regex, cleanReplacement).trim();
    } catch (_) {
      return text;
    }
  }

  /// 对一组已解析的回复逐条清洗，并丢弃清洗后为空的消息。
  List<String> cleanReplies(List<String> messages) {
    if (activeCleanRegExp == null) return messages;
    final cleaned = <String>[];
    for (final message in messages) {
      final text = cleanReply(message);
      if (text.isNotEmpty) cleaned.add(text);
    }
    return cleaned;
  }

  Map<String, dynamic> toJson() => {
        // temperature 始终写出（可为 null），以区分「用户清空」与「缺省旧数据」。
        'temperature': temperature,
        if (topP != null) 'top_p': topP,
        if (topK != null) 'top_k': topK,
        if (presencePenalty != null) 'presence_penalty': presencePenalty,
        if (frequencyPenalty != null) 'frequency_penalty': frequencyPenalty,
        'clean_enabled': cleanEnabled,
        if (cleanPattern.isNotEmpty) 'clean_pattern': cleanPattern,
        if (cleanReplacement.isNotEmpty) 'clean_replacement': cleanReplacement,
      };

  factory ChatAdvancedOptions.fromJson(Map<String, dynamic> json) {
    double? readDouble(String key, double min, double max) {
      final value = json[key];
      if (value is! num) return null;
      final parsed = value.toDouble();
      return parsed.isFinite && parsed >= min && parsed <= max ? parsed : null;
    }

    int? readInt(String key, int min, int max) {
      final value = json[key];
      if (value is int) return value >= min && value <= max ? value : null;
      if (value is double && value.isFinite && value == value.roundToDouble()) {
        final parsed = value.toInt();
        return parsed >= min && parsed <= max ? parsed : null;
      }
      return null;
    }

    final rawPattern = json['clean_pattern'];
    final rawReplacement = json['clean_replacement'];
    final pattern = rawPattern is String ? rawPattern : '';
    final replacement = rawReplacement is String ? rawReplacement : '';
    return ChatAdvancedOptions(
      temperature: json.containsKey('temperature')
          ? readDouble('temperature', minTemperature, maxTemperature)
          : defaultTemperature,
      topP: readDouble('top_p', minTopP, maxTopP),
      topK: readInt('top_k', minTopK, maxTopK),
      presencePenalty: readDouble('presence_penalty', minPenalty, maxPenalty),
      frequencyPenalty: readDouble('frequency_penalty', minPenalty, maxPenalty),
      // 非法或损坏的清洗规则不得生效，但保留原文便于用户重新编辑。
      cleanEnabled: json['clean_enabled'] == true &&
          pattern.isNotEmpty &&
          validateCleanPattern(pattern) == null,
      cleanPattern: pattern,
      cleanReplacement: replacement,
    );
  }
}
