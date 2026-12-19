import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/chat_advanced_options.dart';
import '../services/llm_service.dart';

/// 角色回复格式：短信短消息 / 括号动作流语C。
enum ChatMessageMode { sms, roleplay }

/// 语C的世界推进风格：不影响用户角色的决定权。
enum RoleplayProgressionStyle { free, story, companionship }

extension RoleplayProgressionStyleX on RoleplayProgressionStyle {
  String get displayName => switch (this) {
        RoleplayProgressionStyle.free => '自由',
        RoleplayProgressionStyle.story => '剧情',
        RoleplayProgressionStyle.companionship => '陪伴',
      };
}

/// 聊天设置：上下文条数、使用的模型、自动压缩、角色记忆池
class ChatSettingsProvider extends ChangeNotifier {
  static const _contextKey = 'chat_context_count';
  static const _modelKey = 'chat_selected_model';
  static const _compressKey = 'chat_compress_enabled';
  static const _compressThresholdKey = 'chat_compress_threshold';
  static const _momentMemoryKey = 'chat_moment_memory_count';
  static const _memoryPoolDisabledKey = 'chat_memory_pool_disabled_sections';
  static const _messageModeKey = 'chat_message_mode';
  static const _stickerButtonKey = 'chat_sticker_button_enabled';
  static const _roleplayStreamKey = 'chat_roleplay_stream_enabled';
  static const _roleplayProgressionKey = 'chat_roleplay_progression_style';
  static const _roleplayChoicesKey = 'chat_roleplay_choices_enabled';
  static const _thinkingLevelKey = 'chat_thinking_level';
  static const _showThinkingDurationKey = 'chat_show_thinking_duration';
  static const _autoMemoryKey = 'chat_auto_memory_enabled';
  static const _autoMemoryIntervalKey = 'chat_auto_memory_interval';
  static const _advancedOptionsKey = ChatAdvancedOptions.storageKey;

  /// 携带上下文条数，0 表示无限制（携带全部记录）
  int _contextCount = 10;
  String? _selectedModelId;

  /// 自动压缩会话（无限制上下文时自动开启；达到模型上下文阈值触发压缩）
  bool _enableCompression = false;

  /// 压缩触发阈值（0.0~1.0，默认 0.7 即 70%）
  double _compressThreshold = 0.7;

  /// 记忆池中「朋友圈记忆」条数：每个角色最近 N 条朋友圈贴文（含全部回复），
  /// 0 表示记忆池不拼入朋友圈内容（默认 3 条）。
  int _momentMemoryCount = 3;
  ChatMessageMode _messageMode = ChatMessageMode.sms;
  bool _showStickerButton = true;
  bool _enableRoleplayStream = true;
  RoleplayProgressionStyle _roleplayProgressionStyle =
      RoleplayProgressionStyle.free;
  bool _enableRoleplayChoices = true;
  ModelThinkingLevel _thinkingLevel = ModelThinkingLevel.defaultLevel;
  bool _showThinkingDuration = true;

  /// 自动总结触发条数的默认值：每累计 10 条消息触发一次 AI 剧情总结。
  static const int defaultAutoMemoryInterval = 10;
  static const int minAutoMemoryInterval = 1;
  static const int maxAutoMemoryInterval = 100;

  /// 记忆点自动托管：开启后私聊每累计 [autoMemoryInterval] 条消息，AI 自动
  /// 整理剧情推进并记录到记忆点的「AI 托管」分区（见 AutoMemoryService）。
  bool _autoMemoryEnabled = false;

  /// 自动总结触发条数：对话每累计 N 条消息触发一次 AI 剧情总结（1~100，默认 10）。
  int _autoMemoryInterval = defaultAutoMemoryInterval;

  /// 高级选项：采样参数（temperature / top_p / top_k / presence_penalty /
  /// frequency_penalty）与 AI 回复正则清洗规则。
  ChatAdvancedOptions _advancedOptions = ChatAdvancedOptions.defaults;

  /// 记忆池按角色停用的来源（key=角色 id，value=停用的来源标题集合，
  /// 标题见 MemoryPoolBuilder 的 kPrivateSectionTitle 等常量）。
  Map<String, Set<String>> _disabledPoolSections = {};

  int get contextCount => _contextCount;
  String? get selectedModelId => _selectedModelId;
  bool get enableCompression => _enableCompression;
  double get compressThreshold => _compressThreshold;
  int get momentMemoryCount => _momentMemoryCount;
  ChatMessageMode get messageMode => _messageMode;
  bool get isRoleplayMode => _messageMode == ChatMessageMode.roleplay;
  bool get showStickerButton => _showStickerButton;
  bool get enableRoleplayStream => _enableRoleplayStream;
  RoleplayProgressionStyle get roleplayProgressionStyle =>
      _roleplayProgressionStyle;
  bool get enableRoleplayChoices => _enableRoleplayChoices;
  ModelThinkingLevel get thinkingLevel => _thinkingLevel;
  bool get showThinkingDuration => _showThinkingDuration;
  bool get autoMemoryEnabled => _autoMemoryEnabled;
  int get autoMemoryInterval => _autoMemoryInterval;
  ChatAdvancedOptions get advancedOptions => _advancedOptions;

  /// 该角色记忆池中已停用的来源标题集合（停用后不拼入提示词）
  Set<String> disabledPoolSectionsFor(String characterId) =>
      _disabledPoolSections[characterId] ?? const {};

  /// 是否为无限制上下文
  bool get isUnlimitedContext => _contextCount == 0;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _contextCount = prefs.getInt(_contextKey) ?? 10;
    if (_contextCount < 0) _contextCount = 0;
    _selectedModelId = prefs.getString(_modelKey);
    _enableCompression = prefs.getBool(_compressKey) ?? false;
    _compressThreshold = prefs.getDouble(_compressThresholdKey) ?? 0.7;
    if (_compressThreshold <= 0 || _compressThreshold > 1) {
      _compressThreshold = 0.7;
    }
    _momentMemoryCount = prefs.getInt(_momentMemoryKey) ?? 3;
    if (_momentMemoryCount < 0) _momentMemoryCount = 0;
    _messageMode = ChatMessageMode.values.firstWhere(
      (mode) => mode.name == prefs.getString(_messageModeKey),
      orElse: () => ChatMessageMode.sms,
    );
    _showStickerButton = prefs.getBool(_stickerButtonKey) ?? true;
    _enableRoleplayStream = prefs.getBool(_roleplayStreamKey) ?? true;
    _roleplayProgressionStyle = RoleplayProgressionStyle.values.firstWhere(
      (style) => style.name == prefs.getString(_roleplayProgressionKey),
      orElse: () => RoleplayProgressionStyle.free,
    );
    _enableRoleplayChoices = prefs.getBool(_roleplayChoicesKey) ?? true;
    _thinkingLevel = ModelThinkingLevel.values.firstWhere(
      // 旧枚举名 medium 迁移为 defaultLevel
      (l) =>
          l.name == prefs.getString(_thinkingLevelKey) ||
          (prefs.getString(_thinkingLevelKey) == 'medium' &&
              l == ModelThinkingLevel.defaultLevel),
      orElse: () => ModelThinkingLevel.defaultLevel,
    );
    // 同步到 LLM 请求层
    LLMService.thinkingLevel = _thinkingLevel;
    _showThinkingDuration = prefs.getBool(_showThinkingDurationKey) ?? true;
    _autoMemoryEnabled = prefs.getBool(_autoMemoryKey) ?? false;
    _autoMemoryInterval = (prefs.getInt(_autoMemoryIntervalKey) ??
            defaultAutoMemoryInterval)
        .clamp(minAutoMemoryInterval, maxAutoMemoryInterval);
    _advancedOptions = ChatAdvancedOptions.defaults;
    final advancedRaw = prefs.getString(_advancedOptionsKey);
    if (advancedRaw != null && advancedRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(advancedRaw);
        if (decoded is Map<String, dynamic>) {
          _advancedOptions = ChatAdvancedOptions.fromJson(decoded);
        }
      } catch (_) {
        _advancedOptions = ChatAdvancedOptions.defaults;
      }
    }
    final raw = prefs.getString(_memoryPoolDisabledKey);
    _disabledPoolSections = {};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        _disabledPoolSections = decoded.map((k, v) =>
            MapEntry(k, Set<String>.from((v as List).cast<String>())));
      } catch (_) {
        _disabledPoolSections = {};
      }
    }
    notifyListeners();
  }

  /// 设置上下文条数；0 表示无限制，默认同时开启角色会话压缩。
  /// 一般智能体可关闭自动开启压缩，因为它不使用角色摘要。
  Future<void> setContextCount(int count,
      {bool enableCompressionWhenUnlimited = true}) async {
    _contextCount = count < 0 ? 0 : count;
    if (_contextCount == 0 && enableCompressionWhenUnlimited) {
      // 无限制上下文时自动开启压缩会话（到达 70% 阈值自动压缩）
      _enableCompression = true;
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_contextKey, _contextCount);
    await prefs.setBool(_compressKey, _enableCompression);
  }

  Future<void> setSelectedModel(String? modelId) async {
    _selectedModelId = modelId;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    if (modelId == null) {
      await prefs.remove(_modelKey);
    } else {
      await prefs.setString(_modelKey, modelId);
    }
  }

  /// 未选择聊天模型（或已选模型已被删除）且当前仅有一个可用模型时，
  /// 自动选中它，免去用户手动到「聊天设置」里点一次。
  /// 返回是否发生了自动选中。
  Future<bool> ensureSoleModelSelected(List<String> availableModelIds) async {
    if (availableModelIds.length != 1) return false;
    final sole = availableModelIds.first;
    if (_selectedModelId == sole) return false;
    // 已选且仍有效时不覆盖用户的选择
    if (_selectedModelId != null &&
        _selectedModelId!.isNotEmpty &&
        availableModelIds.contains(_selectedModelId)) {
      return false;
    }
    await setSelectedModel(sole);
    return true;
  }

  Future<void> setEnableCompression(bool value) async {
    _enableCompression = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_compressKey, value);
  }

  /// 设置压缩触发阈值（0.0~1.0）
  Future<void> setCompressThreshold(double value) async {
    _compressThreshold = value.clamp(0.0, 1.0);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_compressThresholdKey, _compressThreshold);
  }

  /// 设置记忆池中「朋友圈记忆」条数（0 = 记忆池不拼入朋友圈内容）
  Future<void> setMomentMemoryCount(int count) async {
    _momentMemoryCount = count < 0 ? 0 : count;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_momentMemoryKey, _momentMemoryCount);
  }

  Future<void> setMessageMode(ChatMessageMode mode) async {
    _messageMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_messageModeKey, mode.name);
  }

  /// 设置是否在聊天输入框旁显示表情按钮。
  Future<void> setShowStickerButton(bool value) async {
    _showStickerButton = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_stickerButtonKey, value);
  }

  /// 语C回复是否使用 SSE 流式输出；关闭时回退为普通一次性纯文本请求。
  Future<void> setEnableRoleplayStream(bool value) async {
    _enableRoleplayStream = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_roleplayStreamKey, value);
  }

  Future<void> setRoleplayProgressionStyle(
      RoleplayProgressionStyle style) async {
    _roleplayProgressionStyle = style;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_roleplayProgressionKey, style.name);
  }

  Future<void> setEnableRoleplayChoices(bool value) async {
    _enableRoleplayChoices = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_roleplayChoicesKey, value);
  }

  /// 设置模型思考强度，并同步到 LLM 请求层。
  Future<void> setThinkingLevel(ModelThinkingLevel level) async {
    _thinkingLevel = level;
    LLMService.thinkingLevel = level;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_thinkingLevelKey, level.name);
  }

  /// 是否在 AI 回复上方显示思考时长（不计入正文、不回传模型）。
  Future<void> setShowThinkingDuration(bool value) async {
    _showThinkingDuration = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showThinkingDurationKey, value);
  }

  /// 设置「记忆点自动托管」开关。
  Future<void> setAutoMemoryEnabled(bool value) async {
    _autoMemoryEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoMemoryKey, value);
  }

  /// 设置自动总结触发条数：每累计 N 条消息触发一次 AI 剧情总结（超出范围自动钳制）。
  Future<void> setAutoMemoryInterval(int value) async {
    _autoMemoryInterval =
        value.clamp(minAutoMemoryInterval, maxAutoMemoryInterval);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_autoMemoryIntervalKey, _autoMemoryInterval);
  }

  /// 保存聊天高级选项（采样参数 + 回复正则清洗），并持久化。
  Future<void> setAdvancedOptions(ChatAdvancedOptions options) async {
    _advancedOptions = options;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_advancedOptionsKey, jsonEncode(options.toJson()));
  }

  /// 恢复高级选项默认值（不发送自定义采样参数，关闭回复清洗）。
  Future<void> resetAdvancedOptions() =>
      setAdvancedOptions(ChatAdvancedOptions.defaults);

  /// 设置角色记忆池某来源（标题见 MemoryPoolBuilder 常量）的启停。
  /// [enabled] 为 false 时该角色拼接提示词时将跳过该来源。
  Future<void> setPoolSectionEnabled(
    String characterId,
    String sectionTitle,
    bool enabled,
  ) async {
    final set = Set<String>.from(
      _disabledPoolSections[characterId] ?? const <String>{},
    );
    if (enabled) {
      set.remove(sectionTitle);
    } else {
      set.add(sectionTitle);
    }
    if (set.isEmpty) {
      _disabledPoolSections.remove(characterId);
    } else {
      _disabledPoolSections[characterId] = set;
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _memoryPoolDisabledKey, jsonEncode(_disabledPoolSections));
  }
}
