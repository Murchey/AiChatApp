import 'package:ai_chat/models/character.dart';
import 'package:ai_chat/models/conversation.dart';
import 'package:ai_chat/providers/api_provider.dart';
import 'package:ai_chat/providers/character_provider.dart';
import 'package:ai_chat/providers/chat_provider.dart';
import 'package:ai_chat/providers/chat_settings_provider.dart';
import 'package:ai_chat/screens/chat_settings_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestChat extends ChatProvider {
  @override
  List<Conversation> get conversations => [
        Conversation(
          id: 'conversation-1',
          characterId: 'character-1',
          characterName: '陈千语',
        ),
      ];
}

class _TestCharacters extends CharacterProvider {
  @override
  Character? getCharacterById(String id) => Character(
        id: 'character-1',
        name: '陈千语',
        isGeneralAgent: false,
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('聊天设置可自定义自动总结触发条数并保存', (tester) async {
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
        home: ChatSettingsScreen(conversationId: 'conversation-1'),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
        find.byKey(const Key('auto-memory-interval-value')), 400,
        scrollable: find.byType(Scrollable).first);
    // scrollUntilVisible 可能把目标停在顶部导航栏下方，向下回滚一点避免被玻璃导航栏遮挡。
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.text('自动总结触发条数'), findsOneWidget);
    expect(find.text('每 10 条'), findsOneWidget);
    expect(find.textContaining('每累计 10 条消息'), findsOneWidget);

    await tester.tap(find.byKey(const Key('auto-memory-interval-value')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('auto-memory-interval-input')), findsOneWidget);

    await tester.enterText(
        find.byKey(const Key('auto-memory-interval-input')), '25');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(settings.autoMemoryInterval, 25);
    expect(find.text('每 25 条'), findsOneWidget);
    expect(find.textContaining('每累计 25 条消息'), findsOneWidget);

    // 越界输入在保存时被钳制为上限 100。
    await tester.tap(find.byKey(const Key('auto-memory-interval-value')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('auto-memory-interval-input')), '999');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(settings.autoMemoryInterval, 100);
    expect(find.text('每 100 条'), findsOneWidget);
  });
}
