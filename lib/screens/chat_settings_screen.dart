import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../config/theme.dart';
import '../models/chat_advanced_options.dart';
import '../providers/api_provider.dart';
import '../providers/chat_provider.dart';
import '../providers/character_provider.dart';
import '../providers/chat_settings_provider.dart';
import '../services/llm_service.dart';
import '../widgets/settings/settings_ui.dart';
import 'chat_advanced_settings_screen.dart';

/// 上下文条数上限（滑条最右端为【无限制】）
const int kMaxContextCount = 999;

/// 滑条最大值：kMaxContextCount 时为有限条数，此值表示【无限制】
const int kUnlimitedSliderValue = kMaxContextCount + 1;

/// 将上下文长度格式化为易读形式：128000 → 128K、1047576 → 1M
String _formatContextLength(int length) {
  if (length >= 1000000) {
    final m = length / 1000000;
    return m == m.roundToDouble()
        ? '${m.round()}M'
        : '${m.toStringAsFixed(1)}M';
  }
  if (length >= 1000) {
    final k = length / 1000;
    return k == k.roundToDouble()
        ? '${k.round()}K'
        : '${k.toStringAsFixed(1)}K';
  }
  return '$length';
}

/// 聊天设置页【高级选项】卡的摘要文案。
String _advancedOptionsSummary(ChatAdvancedOptions options) {
  final parts = <String>[];
  if (options.hasCustomSampling) {
    parts.add('已自定义 ${options.customSamplingCount} 个采样参数');
  }
  if (options.hasActiveCleanRule) parts.add('回复清洗已开启');
  if (options.cleanEnabled && !options.hasActiveCleanRule) {
    parts.add('回复清洗规则无效');
  }
  return parts.isEmpty ? 'temperature、top_p 等采样参数 · AI 回复正则清洗' : parts.join(' · ');
}

/// 聊天设置页面 - 上下文条数、自动压缩、使用的模型
class ChatSettingsScreen extends StatelessWidget {
  const ChatSettingsScreen({super.key, this.conversationId, this.characterId});

  /// 当前会话 id：用于在页面顶部展示该会话的上下文使用情况
  final String? conversationId;
  final String? characterId;

  /// 当前会话上下文使用情况：已用 token / 模型上下文长度 / 进度与压缩阈值标记
  Widget _buildContextUsageSection(
    BuildContext context,
    ChatSettingsProvider settings,
    ApiProvider api,
    ChatProvider chat, {
    required bool isGeneralAgent,
  }) {
    // 使用当前设置的上下文条数重算展示值，避免沿用上次请求或全量上下文缓存。
    final tokens = chat.getContextTokens(
      conversationId!,
      contextCount: settings.contextCount,
      isGeneralAgent: isGeneralAgent,
    );
    final model = api.getModelById(settings.selectedModelId);
    final contextLength = model?.contextLength ?? 0;
    final usage = contextLength > 0 ? (tokens / contextLength) : 0.0;
    final threshold = settings.compressThreshold;
    final overThreshold =
        !isGeneralAgent && contextLength > 0 && usage >= threshold;
    // 升级迁移提示：本会话从未触发过 AI 回复时无系统提示词记录，
    // 统计暂时不含系统提示词，触发一次回复后自动校正
    final missingSystem = !chat.hasSystemTokensRecord(conversationId!);
    final fmt = NumberFormat.decimalPattern();

    return CupertinoListSection.insetGrouped(
      backgroundColor: context.scaffoldColor,
      decoration: BoxDecoration(
        color: context.listBgColor,
        borderRadius: BorderRadius.circular(10),
      ),
      header: const Text('上下文使用情况'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '当前会话',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: context.textPrimaryColor,
                    ),
                  ),
                  Text(
                    contextLength > 0
                        ? '${(usage * 100).clamp(0, 100).round()}%'
                        : '未统计',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: overThreshold
                          ? CupertinoColors.systemOrange
                          : context.accentColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 进度条 + 压缩阈值标记
              LayoutBuilder(
                builder: (ctx, constraints) {
                  final width = constraints.maxWidth;
                  return SizedBox(
                    height: 6,
                    child: Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: SizedBox(
                            width: width,
                            child: ColoredBox(
                              color: context.isDark
                                  ? CupertinoColors.white
                                      .withValues(alpha: 0.15)
                                  : CupertinoColors.black
                                      .withValues(alpha: 0.08),
                            ),
                          ),
                        ),
                        if (contextLength > 0 && usage > 0)
                          FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: usage.clamp(0.0, 1.0),
                            child: Container(
                              decoration: BoxDecoration(
                                color: overThreshold
                                    ? CupertinoColors.systemOrange
                                    : context.accentColor,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        // 压缩阈值刻度线
                        if (!isGeneralAgent &&
                            settings.enableCompression &&
                            contextLength > 0)
                          Positioned(
                            left: (width * threshold - 1).clamp(0.0, width - 2),
                            top: -2,
                            child: Container(
                              width: 2,
                              height: 10,
                              decoration: BoxDecoration(
                                color: overThreshold
                                    ? CupertinoColors.systemOrange
                                    : context.textSecondaryColor,
                                borderRadius: BorderRadius.circular(1),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              Text(
                contextLength > 0
                    ? '已使用 ${fmt.format(tokens)} / ${fmt.format(contextLength)} token'
                    : '未选择模型或模型未配置上下文长度，无法统计',
                style: TextStyle(
                  fontSize: 12,
                  color: context.textSecondaryColor,
                ),
              ),
              if (missingSystem) ...[
                const SizedBox(height: 6),
                const Text(
                  '提示：本会话尚未触发过 AI 回复，统计暂时不含系统提示词；'
                  '触发一次 AI 回复后自动校正。',
                  style: TextStyle(
                    fontSize: 12,
                    color: CupertinoColors.systemOrange,
                  ),
                ),
              ],
              if (!isGeneralAgent) ...[
                const SizedBox(height: 10),
                // 手动压缩对话按钮
                SizedBox(
                  width: double.infinity,
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    borderRadius: BorderRadius.circular(8),
                    color: context.accentColor.withValues(alpha: 0.12),
                    onPressed: () =>
                        _handleManualCompress(context, settings, api, chat),
                    child: Text(
                      '压缩对话',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: context.accentColor,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '立即压缩更早的历史消息为一段摘要，保留最近 20 条',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.textSecondaryColor,
                  ),
                ),
                if (overThreshold && settings.enableCompression) ...[
                  const SizedBox(height: 4),
                  Text(
                    '已达压缩阈值（${(threshold * 100).round()}%），下次发送将自动压缩更早的历史消息',
                    style: const TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.systemOrange,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 弹出上下文条数编辑弹窗（点击显示小窗触发）
  void _showEditContextCount(
      BuildContext context, ChatSettingsProvider settings,
      {required bool isGeneralAgent}) {
    final controller = TextEditingController(
      text: settings.isUnlimitedContext ? '' : '${settings.contextCount}',
    );
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('设置上下文条数'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 4),
            Text(
              isGeneralAgent
                  ? '输入 1~$kMaxContextCount 条，输入 0 表示无限制'
                  : '输入 1~$kMaxContextCount 条，输入 0 表示无限制（将自动开启压缩会话）',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: context.textSecondaryColor,
              ),
            ),
            const SizedBox(height: 12),
            CupertinoTextField(
              controller: controller,
              placeholder: '如 30',
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
          ],
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              final n = int.tryParse(controller.text.trim());
              if (n != null) {
                settings.setContextCount(
                  n <= 0 ? 0 : (n > kMaxContextCount ? kMaxContextCount : n),
                  enableCompressionWhenUnlimited: !isGeneralAgent,
                );
              }
              Navigator.pop(ctx);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  /// 弹出「自动总结触发条数」编辑弹窗（点击条数胶囊触发）
  void _showEditAutoMemoryInterval(
      BuildContext context, ChatSettingsProvider settings) {
    final controller = TextEditingController(text: '${settings.autoMemoryInterval}');
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('自动总结触发条数'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 4),
            Text(
              '输入 ${ChatSettingsProvider.minAutoMemoryInterval}~${ChatSettingsProvider.maxAutoMemoryInterval} 条：'
              '对话每累计 N 条消息后，AI 会自动总结剧情并写入记忆点',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: context.textSecondaryColor,
              ),
            ),
            const SizedBox(height: 12),
            CupertinoTextField(
              key: const Key('auto-memory-interval-input'),
              controller: controller,
              placeholder: '如 10',
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
          ],
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              final n = int.tryParse(controller.text.trim());
              if (n != null) {
                settings.setAutoMemoryInterval(n);
              }
              Navigator.pop(ctx);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  /// 点击【压缩对话】：忽略阈值，立即压缩更早的历史消息
  Future<void> _handleManualCompress(
    BuildContext context,
    ChatSettingsProvider settings,
    ApiProvider api,
    ChatProvider chat,
  ) async {
    final model = api.getModelById(settings.selectedModelId);
    // 压缩模型：优先使用「API 设置 → 会话压缩」中单独指定的模型，否则跟随当前聊天模型
    final compressModel = api.getModelById(api.compressionModelId) ?? model;
    if (compressModel == null) {
      if (!context.mounted) return;
      _showTip(context, '请先在「API 设置」中添加模型');
      return;
    }
    final contextLength = model?.contextLength ?? 0;
    final ok = await chat.compressConversationNow(
      conversationId: conversationId!,
      compressModel: compressModel,
      contextLength: contextLength > 0 ? contextLength : 8000,
    );
    if (!context.mounted) return;
    _showTip(context, ok ? '已压缩对话' : chat.lastError ?? '暂无可压缩的消息');
  }

  /// 弹出轻提示对话框
  void _showTip(BuildContext context, String message) {
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        content: Text(message),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<ChatSettingsProvider>();
    final api = context.watch<ApiProvider>();
    final chat = context.watch<ChatProvider>();
    final conversation =
        chat.conversations.where((c) => c.id == conversationId).firstOrNull;
    final id = characterId ?? conversation?.characterId;
    final isGeneralAgent = id != null &&
        (context
                .watch<CharacterProvider>()
                .getCharacterById(id)
                ?.isGeneralAgent ??
            false);
    final segmentedTextColor = context.accentColor.computeLuminance() > 0.5
        ? CupertinoColors.black
        : CupertinoColors.white;

    // 滑条取值：无限制时为滑条最大值，否则为条数
    final sliderValue = settings.isUnlimitedContext
        ? kUnlimitedSliderValue.toDouble()
        : settings.contextCount.clamp(1, kMaxContextCount).toDouble();

    return CupertinoPageScaffold(
      navigationBar: settingsNavigationBar(context, '聊天设置', legacy: true),
      backgroundColor: context.scaffoldColor,
      child: ListView(
        children: [
          const SizedBox(height: 12),
          if (isGeneralAgent)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Text(
                '上下文条数、模型和思考强度等设置在会话间共享，修改后将影响其他会话。',
                style:
                    TextStyle(fontSize: 12, color: context.textSecondaryColor),
              ),
            ),
          // 当前会话的上下文使用情况
          if (conversationId != null)
            _buildContextUsageSection(context, settings, api, chat,
                isGeneralAgent: isGeneralAgent),
          if (conversationId != null) const SizedBox(height: 12),
          // 上下文条数
          CupertinoListSection.insetGrouped(
            backgroundColor: context.scaffoldColor,
            decoration: BoxDecoration(
              color: context.listBgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            header: const Text('上下文'),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '携带上下文条数',
                          style: TextStyle(
                            fontSize: 16,
                            color: context.textPrimaryColor,
                          ),
                        ),
                        // 显示小窗：点击可精确输入条数
                        GestureDetector(
                          onTap: () => _showEditContextCount(context, settings,
                              isGeneralAgent: isGeneralAgent),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  context.accentColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              settings.isUnlimitedContext
                                  ? '无限制'
                                  : '${settings.contextCount} 条',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: context.accentColor,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    // 滑条占满整个区块宽度，最右端为【无限制】
                    SizedBox(
                      width: double.infinity,
                      child: CupertinoSlider(
                        value: sliderValue,
                        min: 1,
                        max: kUnlimitedSliderValue.toDouble(),
                        divisions: kUnlimitedSliderValue - 1,
                        activeColor: context.accentColor,
                        onChanged: (value) {
                          final rounded = value.round();
                          settings.setContextCount(
                            rounded >= kUnlimitedSliderValue ? 0 : rounded,
                            enableCompressionWhenUnlimited: !isGeneralAgent,
                          );
                        },
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '1',
                          style: TextStyle(
                            fontSize: 11,
                            color: context.textSecondaryColor,
                          ),
                        ),
                        Text(
                          '无限制',
                          style: TextStyle(
                            fontSize: 11,
                            color: context.textSecondaryColor,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '发送消息时携带最近的对话记录作为上下文；点击上方数字可精确设置条数',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.textSecondaryColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          // 朋友圈记忆（角色记忆池的一部分）
          if (!isGeneralAgent)
            CupertinoListSection.insetGrouped(
              backgroundColor: context.scaffoldColor,
              decoration: BoxDecoration(
                color: context.listBgColor,
                borderRadius: BorderRadius.circular(10),
              ),
              header: const Text('朋友圈记忆'),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '记忆池携带朋友圈条数',
                            style: TextStyle(
                              fontSize: 16,
                              color: context.textPrimaryColor,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  context.accentColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              settings.momentMemoryCount == 0
                                  ? '不携带'
                                  : '${settings.momentMemoryCount} 条',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: context.accentColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        width: double.infinity,
                        child: CupertinoSlider(
                          value: settings.momentMemoryCount
                              .clamp(0, 10)
                              .toDouble(),
                          min: 0,
                          max: 10,
                          divisions: 10,
                          activeColor: context.accentColor,
                          onChanged: (value) =>
                              settings.setMomentMemoryCount(value.round()),
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '0（不携带）',
                            style: TextStyle(
                              fontSize: 11,
                              color: context.textSecondaryColor,
                            ),
                          ),
                          Text(
                            '10',
                            style: TextStyle(
                              fontSize: 11,
                              color: context.textSecondaryColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '角色在私聊 / 群聊 / 朋友圈互动时，记忆池将携带最近 N 条该角色发布的朋友圈贴文（含全部点赞与评论），让角色记得发过什么',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.textSecondaryColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          if (!isGeneralAgent)
            CupertinoListSection.insetGrouped(
              backgroundColor: context.scaffoldColor,
              decoration: BoxDecoration(
                color: context.listBgColor,
                borderRadius: BorderRadius.circular(10),
              ),
              header: const Text('回复格式'),
              children: [
                CupertinoListTile(
                  title: const Text('语C推进风格'),
                  trailing: CupertinoSlidingSegmentedControl<
                      RoleplayProgressionStyle>(
                    groupValue: settings.roleplayProgressionStyle,
                    backgroundColor: context.fieldBgColor,
                    thumbColor: context.accentColor,
                    padding: const EdgeInsets.all(3),
                    children: {
                      for (final style in RoleplayProgressionStyle.values)
                        style: Text(style.displayName,
                            style: TextStyle(color: segmentedTextColor)),
                    },
                    onValueChanged: (style) {
                      if (settings.isRoleplayMode && style != null) {
                        settings.setRoleplayProgressionStyle(style);
                      }
                    },
                  ),
                ),
                CupertinoListTile(
                  title: const Text('语C/短信模式'),
                  trailing: CupertinoSlidingSegmentedControl<ChatMessageMode>(
                    // 不使用 Cupertino 默认蓝灰配色，跟随应用自定义浅色/暗色主题。
                    backgroundColor: context.fieldBgColor,
                    thumbColor: context.accentColor,
                    padding: const EdgeInsets.all(3),
                    groupValue: settings.messageMode,
                    children: {
                      ChatMessageMode.sms: Text(
                        '短信',
                        style: TextStyle(color: segmentedTextColor),
                      ),
                      ChatMessageMode.roleplay: Text(
                        '语C',
                        style: TextStyle(color: segmentedTextColor),
                      ),
                    },
                    onValueChanged: (mode) {
                      if (mode != null) settings.setMessageMode(mode);
                    },
                  ),
                ),
              ],
            ),
          // 输入框显示选项
          CupertinoListSection.insetGrouped(
            backgroundColor: context.scaffoldColor,
            decoration: BoxDecoration(
              color: context.listBgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            header: const Text('输入框'),
            children: [
              if (!isGeneralAgent)
                CupertinoListTile(
                  title: const Text('生成语C候选行动'),
                  trailing: CupertinoSwitch(
                    value: settings.enableRoleplayChoices,
                    onChanged: settings.isRoleplayMode
                        ? settings.setEnableRoleplayChoices
                        : null,
                  ),
                ),
              if (!isGeneralAgent)
                CupertinoListTile(
                  title: const Text('语C流式回复'),
                  trailing: CupertinoSwitch(
                    value: settings.enableRoleplayStream,
                    onChanged: settings.isRoleplayMode
                        ? settings.setEnableRoleplayStream
                        : null,
                  ),
                ),
              CupertinoListTile(
                title: const Text('显示表情按钮'),
                trailing: CupertinoSwitch(
                  value: settings.showStickerButton,
                  onChanged: settings.setShowStickerButton,
                ),
              ),
            ],
          ),
          // 压缩会话仅适用于角色对话。
          if (!isGeneralAgent)
            CupertinoListSection.insetGrouped(
              backgroundColor: context.scaffoldColor,
              decoration: BoxDecoration(
                color: context.listBgColor,
                borderRadius: BorderRadius.circular(10),
              ),
              header: const Text('压缩会话'),
              children: [
                CupertinoListTile(
                  title: const Text('自动压缩历史消息'),
                  trailing: CupertinoSwitch(
                    value: settings.enableCompression,
                    onChanged: (v) => settings.setEnableCompression(v),
                  ),
                ),
                // 压缩触发阈值（可手动调整）
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '压缩触发阈值',
                            style: TextStyle(
                              fontSize: 16,
                              color: context.textPrimaryColor,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  context.accentColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${(settings.compressThreshold * 100).round()}%',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: context.accentColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        width: double.infinity,
                        child: CupertinoSlider(
                          value: settings.compressThreshold,
                          min: 0.3,
                          max: 0.9,
                          divisions: 12,
                          activeColor: context.accentColor,
                          onChanged: (v) => settings.setCompressThreshold(v),
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '30%',
                            style: TextStyle(
                              fontSize: 11,
                              color: context.textSecondaryColor,
                            ),
                          ),
                          Text(
                            '90%',
                            style: TextStyle(
                              fontSize: 11,
                              color: context.textSecondaryColor,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          // 记忆点自动托管
          if (!isGeneralAgent)
            CupertinoListSection.insetGrouped(
              backgroundColor: context.scaffoldColor,
              decoration: BoxDecoration(
                color: context.listBgColor,
                borderRadius: BorderRadius.circular(10),
              ),
              header: const Text('记忆点自动托管'),
              children: [
                CupertinoListTile(
                  title: const Text('自动记录剧情记忆'),
                  trailing: CupertinoSwitch(
                    value: settings.autoMemoryEnabled,
                    onChanged: settings.setAutoMemoryEnabled,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '自动总结触发条数',
                          style: TextStyle(
                            fontSize: 16,
                            color: context.textPrimaryColor,
                          ),
                        ),
                      ),
                      GestureDetector(
                        key: const Key('auto-memory-interval-value'),
                        onTap: () =>
                            _showEditAutoMemoryInterval(context, settings),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: context.accentColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '每 ${settings.autoMemoryInterval} 条',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: context.accentColor,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                  child: Text(
                    '开启后，对话每累计 ${settings.autoMemoryInterval} 条消息，AI 会自动总结剧情推进并写入记忆点的「AI 托管」分区；点按上方条数可自定义（${ChatSettingsProvider.minAutoMemoryInterval}~${ChatSettingsProvider.maxAutoMemoryInterval} 条）。托管记忆会随提示词回传给模型，可在「记忆点管理」中查看、搜索或批量删除。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: context.textSecondaryColor,
                    ),
                  ),
                ),
              ],
            ),
          if (!isGeneralAgent) const SizedBox(height: 12),
          if (!isGeneralAgent)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '上下文设为【无限制】时将自动开启压缩会话；压缩使用的模型可在「API 设置 → 会话压缩」中单独指定。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: context.textSecondaryColor,
                ),
              ),
            ),
          // 使用的模型
          CupertinoListSection.insetGrouped(
            backgroundColor: context.scaffoldColor,
            decoration: BoxDecoration(
              color: context.listBgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            header: const Text('使用的模型'),
            children: [
              if (api.models.isEmpty)
                CupertinoListTile(
                  title: Text(
                    '暂无可用模型，请先到 API 设置中添加',
                    style: TextStyle(
                      fontSize: 14,
                      color: context.textSecondaryColor,
                    ),
                  ),
                )
              else
                for (final model in api.models)
                  CupertinoListTile(
                    leading: Icon(
                      model.id == settings.selectedModelId
                          ? CupertinoIcons.check_mark_circled_solid
                          : CupertinoIcons.circle,
                      color: model.id == settings.selectedModelId
                          ? context.accentColor
                          : context.textSecondaryColor,
                    ),
                    title: Text(
                      model.displayName,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        color: context.textPrimaryColor,
                      ),
                    ),
                    subtitle: Text(
                      '${model.modelName}（${_formatContextLength(model.contextLength)}）',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.textSecondaryColor,
                      ),
                    ),
                    onTap: () {
                      settings.setSelectedModel(model.id);
                    },
                  ),
            ],
          ),
          if (api.models.isNotEmpty) ...[
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '添加模型后，可在聊天输入框的加号面板中使用【功能检测】测试该模型是否支持图片发送；【相册】【拍照】始终可用，检测结果会记住，用于提示该模型识别图片的能力（如朋友圈图文互动）。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: context.textSecondaryColor,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          // 模型思考强度
          CupertinoListSection.insetGrouped(
            backgroundColor: context.scaffoldColor,
            decoration: BoxDecoration(
              color: context.listBgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            header: const Text('模型思考强度'),
            children: [
              const CupertinoListTile(
                title: Text('思考强度'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: SizedBox(
                  width: double.infinity,
                  child: CupertinoSlidingSegmentedControl<ModelThinkingLevel>(
                    groupValue: settings.thinkingLevel,
                    backgroundColor: context.fieldBgColor,
                    thumbColor: context.accentColor,
                    padding: const EdgeInsets.all(3),
                    children: {
                      for (final level in ModelThinkingLevel.values)
                        level: Text(
                          level.displayName,
                          style: TextStyle(color: segmentedTextColor),
                        ),
                    },
                    onValueChanged: (level) {
                      if (level != null) settings.setThinkingLevel(level);
                    },
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Text(
                  '是否生效取决于模型是否支持思考/推理参数；'
                  '「默认」不附加额外字段，兼容 MiMo / Qwen / DeepSeek / GPT 等。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: context.textSecondaryColor,
                  ),
                ),
              ),
              CupertinoListTile(
                title: const Text('显示 AI 思考时长'),
                trailing: CupertinoSwitch(
                  value: settings.showThinkingDuration,
                  onChanged: (v) => settings.setShowThinkingDuration(v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 高级选项：采样参数与 AI 回复正则清洗（二级页面）
          CupertinoListSection.insetGrouped(
            backgroundColor: context.scaffoldColor,
            decoration: BoxDecoration(
              color: context.listBgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            header: const Text('高级选项'),
            children: [
              CupertinoListTile(
                key: const Key('advanced-options-entry'),
                title: const Text('采样参数与回复清洗'),
                subtitle: Text(
                  _advancedOptionsSummary(settings.advancedOptions),
                  style: TextStyle(
                    fontSize: 12,
                    color: context.textSecondaryColor,
                  ),
                ),
                trailing: Icon(
                  CupertinoIcons.chevron_right,
                  size: 18,
                  color: context.textSecondaryColor,
                ),
                onTap: () => Navigator.of(context).push(
                  CupertinoPageRoute(
                    builder: (_) => const ChatAdvancedSettingsScreen(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
