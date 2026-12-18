import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/theme.dart';
import '../models/chat_advanced_options.dart';
import '../providers/chat_settings_provider.dart';
import '../widgets/settings/settings_ui.dart';

typedef _OptionDoubleUpdater = ChatAdvancedOptions Function(
    ChatAdvancedOptions options, double? value);

/// 聊天设置 →【高级选项】二级页面。
///
/// 可调节 AI 聊天回复的采样参数（temperature / top_p / top_k /
/// presence_penalty / frequency_penalty），并配置一条作用于 AI 回复正文的
/// 正则清洗规则（匹配内容可删除或替换）。所有修改即时持久化。
class ChatAdvancedSettingsScreen extends StatefulWidget {
  const ChatAdvancedSettingsScreen({super.key});

  @override
  State<ChatAdvancedSettingsScreen> createState() =>
      _ChatAdvancedSettingsScreenState();
}

class _ChatAdvancedSettingsScreenState
    extends State<ChatAdvancedSettingsScreen> {
  late final ChatSettingsProvider _settings;

  late final TextEditingController _temperatureController;
  late final TextEditingController _topPController;
  late final TextEditingController _topKController;
  late final TextEditingController _presencePenaltyController;
  late final TextEditingController _frequencyPenaltyController;
  late final TextEditingController _cleanPatternController;
  late final TextEditingController _cleanReplacementController;
  final TextEditingController _previewController = TextEditingController(
    text: '（轻轻叹了口气）好吧，我知道了。',
  );

  String? _temperatureError;
  String? _topPError;
  String? _topKError;
  String? _presencePenaltyError;
  String? _frequencyPenaltyError;
  String? _cleanPatternError;

  @override
  void initState() {
    super.initState();
    _settings = context.read<ChatSettingsProvider>();
    final options = _settings.advancedOptions;
    _temperatureController =
        TextEditingController(text: _formatNumber(options.temperature));
    _topPController = TextEditingController(text: _formatNumber(options.topP));
    _topKController =
        TextEditingController(text: options.topK?.toString() ?? '');
    _presencePenaltyController =
        TextEditingController(text: _formatNumber(options.presencePenalty));
    _frequencyPenaltyController =
        TextEditingController(text: _formatNumber(options.frequencyPenalty));
    _cleanPatternController = TextEditingController(text: options.cleanPattern);
    _cleanReplacementController =
        TextEditingController(text: options.cleanReplacement);
  }

  @override
  void dispose() {
    _temperatureController.dispose();
    _topPController.dispose();
    _topKController.dispose();
    _presencePenaltyController.dispose();
    _frequencyPenaltyController.dispose();
    _cleanPatternController.dispose();
    _cleanReplacementController.dispose();
    _previewController.dispose();
    super.dispose();
  }

  /// 数字转编辑文本：去掉多余的尾零（0.90 → 0.9）。
  static String _formatNumber(double? value) {
    if (value == null) return '';
    var text = value.toString();
    if (text.contains('.')) {
      text = text.replaceFirst(RegExp(r'0+$'), '');
      text = text.replaceFirst(RegExp(r'\.$'), '');
    }
    return text;
  }

  void _update(ChatAdvancedOptions Function(ChatAdvancedOptions) change) {
    _settings.setAdvancedOptions(change(_settings.advancedOptions));
  }

  /// 写入一个可空 double 参数；空文本表示不发送该字段。
  void _onDoubleChanged(
    String text, {
    required double min,
    required double max,
    required _OptionDoubleUpdater apply,
    required void Function(String?) setError,
  }) {
    final raw = text.trim();
    if (raw.isEmpty) {
      setState(() => setError(null));
      _update((options) => apply(options, null));
      return;
    }
    final parsed = double.tryParse(raw);
    if (parsed == null || !parsed.isFinite || parsed < min || parsed > max) {
      setState(() => setError('请输入 $min ~ $max 之间的数字'));
      return;
    }
    setState(() => setError(null));
    _update((options) => apply(options, parsed));
  }

  void _onTemperatureChanged(String text) => _onDoubleChanged(
        text,
        min: ChatAdvancedOptions.minTemperature,
        max: ChatAdvancedOptions.maxTemperature,
        apply: (options, value) => options.copyWith(temperature: value),
        setError: (value) => _temperatureError = value,
      );

  void _onTopPChanged(String text) => _onDoubleChanged(
        text,
        min: ChatAdvancedOptions.minTopP,
        max: ChatAdvancedOptions.maxTopP,
        apply: (options, value) => options.copyWith(topP: value),
        setError: (value) => _topPError = value,
      );

  void _onPresencePenaltyChanged(String text) => _onDoubleChanged(
        text,
        min: ChatAdvancedOptions.minPenalty,
        max: ChatAdvancedOptions.maxPenalty,
        apply: (options, value) => options.copyWith(presencePenalty: value),
        setError: (value) => _presencePenaltyError = value,
      );

  void _onFrequencyPenaltyChanged(String text) => _onDoubleChanged(
        text,
        min: ChatAdvancedOptions.minPenalty,
        max: ChatAdvancedOptions.maxPenalty,
        apply: (options, value) => options.copyWith(frequencyPenalty: value),
        setError: (value) => _frequencyPenaltyError = value,
      );

  void _onTopKChanged(String text) {
    final raw = text.trim();
    if (raw.isEmpty) {
      setState(() => _topKError = null);
      _update((options) => options.copyWith(topK: null));
      return;
    }
    final parsed = int.tryParse(raw);
    if (parsed == null || !ChatAdvancedOptions.isValidTopK(parsed)) {
      setState(() => _topKError =
          '请输入 ${ChatAdvancedOptions.minTopK} ~ ${ChatAdvancedOptions.maxTopK} 之间的整数');
      return;
    }
    setState(() => _topKError = null);
    _update((options) => options.copyWith(topK: parsed));
  }

  void _onCleanPatternChanged(String text) {
    final error = ChatAdvancedOptions.validateCleanPattern(text);
    setState(
        () => _cleanPatternError = error == null ? null : '$error（修改尚未生效）');
    if (error == null) {
      _update((options) => options.copyWith(
            cleanPattern: text,
            // 清空表达式时同时关闭开关，避免出现「已启用但无规则」的状态。
            cleanEnabled: text.isEmpty ? false : options.cleanEnabled,
          ));
    }
  }

  void _onCleanEnabledChanged(bool value) {
    if (value) {
      final pattern = _cleanPatternController.text;
      final error = pattern.isEmpty
          ? '请先填写正则表达式再启用清洗'
          : ChatAdvancedOptions.validateCleanPattern(pattern);
      if (error != null) {
        setState(() => _cleanPatternError = error);
        return;
      }
    }
    setState(() => _cleanPatternError =
        ChatAdvancedOptions.validateCleanPattern(_cleanPatternController.text));
    _update((options) => options.copyWith(cleanEnabled: value));
  }

  Future<void> _resetAll() async {
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('恢复默认'),
        content: const Text('将清空自定义采样参数并关闭 AI 回复正则清洗，是否继续？'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _settings.resetAdvancedOptions();
    if (!mounted) return;
    setState(() {
      _temperatureController.clear();
      _topPController.clear();
      _topKController.clear();
      _presencePenaltyController.clear();
      _frequencyPenaltyController.clear();
      _cleanPatternController.clear();
      _cleanReplacementController.clear();
      _temperatureError = null;
      _topPError = null;
      _topKError = null;
      _presencePenaltyError = null;
      _frequencyPenaltyError = null;
      _cleanPatternError = null;
    });
  }

  Widget _numberField({
    required BuildContext context,
    required String title,
    required String description,
    required TextEditingController controller,
    required String placeholder,
    required String? errorText,
    required ValueChanged<String> onChanged,
    Key? fieldKey,
    bool digitsOnly = false,
    bool allowNegative = false,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        color: context.textPrimaryColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: context.textSecondaryColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 92,
                child: CupertinoTextField(
                  key: fieldKey,
                  controller: controller,
                  placeholder: placeholder,
                  textAlign: TextAlign.end,
                  keyboardType: digitsOnly
                      ? TextInputType.number
                      : TextInputType.numberWithOptions(
                          decimal: true, signed: allowNegative),
                  inputFormatters: digitsOnly
                      ? [FilteringTextInputFormatter.digitsOnly]
                      : [
                          FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9.\-]')),
                        ],
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  onChanged: onChanged,
                  clearButtonMode: OverlayVisibilityMode.editing,
                ),
              ),
            ],
          ),
          if (errorText != null) ...[
            const SizedBox(height: 6),
            Text(
              errorText,
              style: const TextStyle(
                fontSize: 12,
                color: CupertinoColors.systemRed,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Text(
        text,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: context.textPrimaryColor,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final advanced = context.watch<ChatSettingsProvider>().advancedOptions;
    final preview = advanced.cleanReply(_previewController.text);
    return CupertinoPageScaffold(
      navigationBar: settingsNavigationBar(
        context,
        '高级选项',
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: _resetAll,
          child: const Text('恢复默认'),
        ),
      ),
      backgroundColor: context.scaffoldColor,
      child: ListView(
        padding: settingsPageContentPadding(context),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              '以下设置仅影响 AI 聊天回复，不影响会话压缩、朋友圈互动等其它 AI 功能。修改即时生效并保存。',
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: context.textSecondaryColor,
              ),
            ),
          ),
          CupertinoListSection.insetGrouped(
            backgroundColor: context.scaffoldColor,
            decoration: BoxDecoration(
              color: context.listBgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            header: const Text('采样参数'),
            footer: const Text(
              '留空表示不发送该字段，由模型或服务商使用默认值。\n'
              'top_k 仅部分服务商支持；presence_penalty / frequency_penalty 仅 OpenAI Chat 格式发送。',
            ),
            children: [
              _numberField(
                context: context,
                fieldKey: const Key('advanced-temperature-field'),
                title: '温度 temperature',
                description: '越高越随机，越低越稳定；范围 0 ~ 2，默认 0.9。',
                controller: _temperatureController,
                placeholder: '模型默认',
                errorText: _temperatureError,
                onChanged: _onTemperatureChanged,
              ),
              _numberField(
                context: context,
                fieldKey: const Key('advanced-top-p-field'),
                title: 'Top P（核采样）',
                description: '按累计概率筛选候选词；范围 0 ~ 1。',
                controller: _topPController,
                placeholder: '模型默认',
                errorText: _topPError,
                onChanged: _onTopPChanged,
              ),
              _numberField(
                context: context,
                fieldKey: const Key('advanced-top-k-field'),
                title: 'Top K',
                description: '每步只从概率最高的 K 个词中采样；正整数。',
                controller: _topKController,
                placeholder: '模型默认',
                errorText: _topKError,
                onChanged: _onTopKChanged,
                digitsOnly: true,
              ),
              _numberField(
                context: context,
                fieldKey: const Key('advanced-presence-penalty-field'),
                title: 'Presence Penalty',
                description: '正值降低重复话题的概率；范围 -2 ~ 2。',
                controller: _presencePenaltyController,
                placeholder: '模型默认',
                errorText: _presencePenaltyError,
                onChanged: _onPresencePenaltyChanged,
                allowNegative: true,
              ),
              _numberField(
                context: context,
                fieldKey: const Key('advanced-frequency-penalty-field'),
                title: 'Frequency Penalty',
                description: '正值降低逐字重复的概率；范围 -2 ~ 2。',
                controller: _frequencyPenaltyController,
                placeholder: '模型默认',
                errorText: _frequencyPenaltyError,
                onChanged: _onFrequencyPenaltyChanged,
                allowNegative: true,
              ),
            ],
          ),
          CupertinoListSection.insetGrouped(
            backgroundColor: context.scaffoldColor,
            decoration: BoxDecoration(
              color: context.listBgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            header: const Text('AI 回复正则清洗'),
            footer: const Text(
              '对每条 AI 最终回复正文做全局替换；命中内容替换为「替换为」框的内容，留空则删除。\n'
              r'^ 与 $ 按行匹配；留空或语法错误时不会生效。',
            ),
            children: [
              CupertinoListTile(
                title: const Text('启用回复正则清洗'),
                subtitle: Text(
                  advanced.hasActiveCleanRule
                      ? '已启用：AI 回复发送前会按下方规则清洗'
                      : '关闭时仅保存规则，不改变 AI 回复',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.textSecondaryColor,
                  ),
                ),
                trailing: CupertinoSwitch(
                  key: const Key('advanced-clean-enabled-switch'),
                  value: advanced.cleanEnabled,
                  onChanged: _onCleanEnabledChanged,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label(context, '正则表达式'),
                    const SizedBox(height: 6),
                    CupertinoTextField(
                      key: const Key('advanced-clean-pattern-field'),
                      controller: _cleanPatternController,
                      placeholder: r'例如：^【.*?】',
                      minLines: 3,
                      maxLines: 6,
                      autocorrect: false,
                      enableSuggestions: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      keyboardType: TextInputType.multiline,
                      padding: const EdgeInsets.all(10),
                      onChanged: _onCleanPatternChanged,
                    ),
                    if (_cleanPatternError != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _cleanPatternError!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: CupertinoColors.systemRed,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label(context, '替换为（留空即删除）'),
                    const SizedBox(height: 6),
                    CupertinoTextField(
                      key: const Key('advanced-clean-replacement-field'),
                      controller: _cleanReplacementController,
                      placeholder: '留空则删除匹配到的内容',
                      autocorrect: false,
                      enableSuggestions: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 10),
                      onChanged: (text) => _update((options) =>
                          options.copyWith(cleanReplacement: text)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          CupertinoListSection.insetGrouped(
            backgroundColor: context.scaffoldColor,
            decoration: BoxDecoration(
              color: context.listBgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            header: const Text('试运行'),
            footer: const Text('仅在本页预览清洗效果，不会发送给模型，也不会改动聊天记录。'),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label(context, '示例文本'),
                    const SizedBox(height: 6),
                    CupertinoTextField(
                      key: const Key('advanced-preview-field'),
                      controller: _previewController,
                      minLines: 2,
                      maxLines: 4,
                      padding: const EdgeInsets.all(10),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 10),
                    _label(context, '清洗结果'),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: context.fieldBgColor,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        preview.isEmpty ? '（清洗结果为空）' : preview,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          color: context.textPrimaryColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
