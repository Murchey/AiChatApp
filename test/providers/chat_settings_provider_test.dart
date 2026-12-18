import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ai_chat/providers/chat_settings_provider.dart';

void main() {
  test('记忆点自动托管开关默认关闭并可持久化', () async {
    SharedPreferences.setMockInitialValues({});
    final provider = ChatSettingsProvider();
    await provider.init();
    expect(provider.autoMemoryEnabled, isFalse);

    await provider.setAutoMemoryEnabled(true);
    expect(provider.autoMemoryEnabled, isTrue);
    expect(
      (await SharedPreferences.getInstance())
          .getBool('chat_auto_memory_enabled'),
      isTrue,
    );

    final reloaded = ChatSettingsProvider();
    await reloaded.init();
    expect(reloaded.autoMemoryEnabled, isTrue);

    await reloaded.setAutoMemoryEnabled(false);
    expect(
      (await SharedPreferences.getInstance())
          .getBool('chat_auto_memory_enabled'),
      isFalse,
    );
  });

  test('高级选项默认值、持久化采样参数与回复清洗', () async {
    SharedPreferences.setMockInitialValues({});
    final provider = ChatSettingsProvider();
    await provider.init();
    expect(provider.advancedOptions.temperature, 0.9);
    expect(provider.advancedOptions.topP, isNull);
    expect(provider.advancedOptions.hasCustomSampling, isFalse);
    expect(provider.advancedOptions.cleanEnabled, isFalse);

    final updated = provider.advancedOptions.copyWith(
      temperature: 0.65,
      topP: 0.85,
      topK: 32,
      presencePenalty: 0.3,
      frequencyPenalty: 0.1,
      cleanEnabled: true,
      cleanPattern: r'（[^）]*）',
    );
    await provider.setAdvancedOptions(updated);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('chat_advanced_options_v1'), isNotNull);

    final reloaded = ChatSettingsProvider();
    await reloaded.init();
    expect(reloaded.advancedOptions.temperature, 0.65);
    expect(reloaded.advancedOptions.topP, 0.85);
    expect(reloaded.advancedOptions.topK, 32);
    expect(reloaded.advancedOptions.presencePenalty, 0.3);
    expect(reloaded.advancedOptions.frequencyPenalty, 0.1);
    expect(reloaded.advancedOptions.cleanEnabled, isTrue);
    expect(reloaded.advancedOptions.cleanReply('（叹气）你好'), '你好');
  });

  test('resetAdvancedOptions 恢复默认并关闭回复清洗', () async {
    SharedPreferences.setMockInitialValues({});
    final provider = ChatSettingsProvider();
    await provider.init();
    await provider.setAdvancedOptions(provider.advancedOptions.copyWith(
      temperature: 0.3,
      topP: 0.5,
      cleanEnabled: true,
      cleanPattern: r'\d+',
    ));
    expect(provider.advancedOptions.hasActiveCleanRule, isTrue);

    await provider.resetAdvancedOptions();
    expect(provider.advancedOptions.temperature, 0.9);
    expect(provider.advancedOptions.topP, isNull);
    expect(provider.advancedOptions.cleanEnabled, isFalse);
    expect(provider.advancedOptions.cleanPattern, isEmpty);

    final reloaded = ChatSettingsProvider();
    await reloaded.init();
    expect(reloaded.advancedOptions.hasCustomSampling, isFalse);
    expect(reloaded.advancedOptions.hasActiveCleanRule, isFalse);
  });
}
