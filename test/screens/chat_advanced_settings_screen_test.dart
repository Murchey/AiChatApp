import 'package:ai_chat/models/character.dart';
import 'package:ai_chat/models/conversation.dart';
import 'package:ai_chat/providers/api_provider.dart';
import 'package:ai_chat/providers/character_provider.dart';
import 'package:ai_chat/providers/chat_provider.dart';
import 'package:ai_chat/providers/chat_settings_provider.dart';
import 'package:ai_chat/screens/chat_advanced_settings_screen.dart';
import 'package:ai_chat/screens/chat_settings_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestChat extends ChatProvider {
  @override
  List<Conversation> get conversations => [
        Conversation(
          id: 'general-conversation',
          characterId: 'general-agent',
          characterName: '助手',
        )
      ];
}

class _TestCharacters extends CharacterProvider {
  @override
  Character? getCharacterById(String id) => Character(
        id: 'general-agent',
        name: '助手',
        isGeneralAgent: true,
      );
}

Widget _advancedScreen(ChatSettingsProvider settings) =>
    ChangeNotifierProvider<ChatSettingsProvider>.value(
      value: settings,
      child: const CupertinoApp(home: ChatAdvancedSettingsScreen()),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('高级选项页展示采样参数与正则清洗并可即时保存', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = ChatSettingsProvider();
    await settings.init();
    await tester.pumpWidget(_advancedScreen(settings));
    await tester.pumpAndSettle();

    expect(find.text('采样参数'), findsOneWidget);
    expect(find.text('温度 temperature'), findsOneWidget);
    expect(find.text('Top P（核采样）'), findsOneWidget);

    // 合法 temperature 即时写入
    await tester.enterText(
        find.byKey(const Key('advanced-temperature-field')), '0.35');
    await tester.pump();
    expect(settings.advancedOptions.temperature, 0.35);

    // 越界输入给出提示且不覆盖已有值
    await tester.enterText(
        find.byKey(const Key('advanced-temperature-field')), '3');
    await tester.pump();
    expect(find.text('请输入 0.0 ~ 2.0 之间的数字'), findsOneWidget);
    expect(settings.advancedOptions.temperature, 0.35);

    // 清空表示不发送该字段（模型默认）
    await tester.enterText(
        find.byKey(const Key('advanced-temperature-field')), '');
    await tester.pump();
    expect(settings.advancedOptions.temperature, isNull);

    // top_p 与 top_k
    await tester.enterText(
        find.byKey(const Key('advanced-top-p-field')), '0.8');
    await tester.pump();
    expect(settings.advancedOptions.topP, 0.8);
    await tester.scrollUntilVisible(
        find.byKey(const Key('advanced-top-k-field')), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.enterText(find.byKey(const Key('advanced-top-k-field')), '40');
    await tester.pump();
    expect(settings.advancedOptions.topK, 40);

    // 滚动到正则清洗区域
    await tester.scrollUntilVisible(
        find.byKey(const Key('advanced-clean-pattern-field')), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('AI 回复正则清洗'), findsOneWidget);

    // 非法正则给出提示且不保存
    await tester.enterText(
        find.byKey(const Key('advanced-clean-pattern-field')), '[');
    await tester.pump();
    expect(find.textContaining('正则表达式无效'), findsOneWidget);
    expect(settings.advancedOptions.cleanPattern, isEmpty);

    // 合法正则保存后可启用，并即时反映到试运行预览
    await tester.enterText(
        find.byKey(const Key('advanced-clean-pattern-field')), r'（[^）]*）');
    await tester.pump();
    expect(settings.advancedOptions.cleanPattern, r'（[^）]*）');

    await tester.tap(find.byKey(const Key('advanced-clean-enabled-switch')));
    await tester.pumpAndSettle();
    expect(settings.advancedOptions.cleanEnabled, isTrue);
    expect(settings.advancedOptions.hasActiveCleanRule, isTrue);

    await tester.scrollUntilVisible(
        find.byKey(const Key('advanced-preview-field')), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('好吧，我知道了。'), findsOneWidget);
  });

  testWidgets('聊天设置页的【高级选项】卡可进入高级选项二级页', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = ChatSettingsProvider();
    await settings.init();
    final chat = _TestChat();
    final characters = _TestCharacters();

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<ChatSettingsProvider>.value(value: settings),
        ChangeNotifierProvider<ApiProvider>(create: (_) => ApiProvider()),
        ChangeNotifierProvider<ChatProvider>.value(value: chat),
        ChangeNotifierProvider<CharacterProvider>.value(value: characters),
      ],
      child: const CupertinoApp(
        home: ChatSettingsScreen(conversationId: 'general-conversation'),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
        find.byKey(const Key('advanced-options-entry')), 400,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('高级选项'), findsOneWidget);

    await tester.tap(find.byKey(const Key('advanced-options-entry')));
    await tester.pumpAndSettle();

    expect(find.byType(ChatAdvancedSettingsScreen), findsOneWidget);
    expect(find.text('采样参数'), findsOneWidget);
    expect(find.text('AI 回复正则清洗'), findsOneWidget);
  });
}
