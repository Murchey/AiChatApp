import 'package:ai_chat/models/chat_advanced_options.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ChatAdvancedOptions 序列化与默认值', () {
    test('默认值保留旧版 temperature 0.9 且不算自定义', () {
      const options = ChatAdvancedOptions.defaults;
      expect(options.temperature, 0.9);
      expect(options.topP, isNull);
      expect(options.topK, isNull);
      expect(options.presencePenalty, isNull);
      expect(options.frequencyPenalty, isNull);
      expect(options.cleanEnabled, isFalse);
      expect(options.hasCustomSampling, isFalse);
      expect(options.customSamplingCount, 0);
      expect(options.hasActiveCleanRule, isFalse);
    });

    test('往返保留所有采样参数与清洗规则', () {
      const options = ChatAdvancedOptions(
        temperature: 0.55,
        topP: 0.8,
        topK: 40,
        presencePenalty: 0.2,
        frequencyPenalty: -0.5,
        cleanEnabled: true,
        cleanPattern: r'（[^）]*）',
        cleanReplacement: ' ',
      );
      final restored = ChatAdvancedOptions.fromJson(options.toJson());
      expect(restored.temperature, 0.55);
      expect(restored.topP, 0.8);
      expect(restored.topK, 40);
      expect(restored.presencePenalty, 0.2);
      expect(restored.frequencyPenalty, -0.5);
      expect(restored.cleanEnabled, isTrue);
      expect(restored.cleanPattern, r'（[^）]*）');
      expect(restored.cleanReplacement, ' ');
      expect(restored.hasCustomSampling, isTrue);
      expect(restored.customSamplingCount, 5);
    });

    test('清空 temperature 往返后仍为 null（不发送该字段）', () {
      final cleared = ChatAdvancedOptions.defaults.copyWith(temperature: null);
      final json = cleared.toJson();
      expect(json.containsKey('temperature'), isTrue);
      expect(json['temperature'], isNull);
      final restored = ChatAdvancedOptions.fromJson(json);
      expect(restored.temperature, isNull);
      expect(restored.hasCustomSampling, isTrue);
      expect(restored.customSamplingCount, 1);
    });

    test('缺少 temperature 键的旧数据按默认 0.9 处理', () {
      final restored = ChatAdvancedOptions.fromJson({'top_p': 0.9});
      expect(restored.temperature, 0.9);
      expect(restored.topP, 0.9);
    });

    test('越界或类型错误的值被忽略', () {
      final restored = ChatAdvancedOptions.fromJson({
        'temperature': 9,
        'top_p': 'x',
        'top_k': 0,
        'presence_penalty': -5,
        'frequency_penalty': 0.5,
      });
      expect(restored.temperature, isNull);
      expect(restored.topP, isNull);
      expect(restored.topK, isNull);
      expect(restored.presencePenalty, isNull);
      expect(restored.frequencyPenalty, 0.5);
    });

    test('存储中的非法正则在读取时不会启用，但原文保留', () {
      final restored = ChatAdvancedOptions.fromJson({
        'temperature': 0.9,
        'clean_enabled': true,
        'clean_pattern': '[',
      });
      expect(restored.cleanEnabled, isFalse);
      expect(restored.hasActiveCleanRule, isFalse);
      expect(restored.cleanPattern, '[');
    });

    test('validateCleanPattern 合法返回 null、非法给出提示', () {
      expect(ChatAdvancedOptions.validateCleanPattern(''), isNull);
      expect(ChatAdvancedOptions.validateCleanPattern(r'（.*?）'), isNull);
      expect(ChatAdvancedOptions.validateCleanPattern('['), contains('无效'));
    });
  });

  group('ChatAdvancedOptions 回复清洗', () {
    test('启用时删除所有匹配内容', () {
      const options = ChatAdvancedOptions(
        cleanEnabled: true,
        cleanPattern: r'（[^）]*）',
      );
      expect(
        options.cleanReply('（叹气）好吧（笑），我知道了。'),
        '好吧，我知道了。',
      );
    });

    test('替换文本支持非空替换', () {
      const options = ChatAdvancedOptions(
        cleanEnabled: true,
        cleanPattern: r'\d+',
        cleanReplacement: '#',
      );
      expect(options.cleanReply('a1b22c'), 'a#b#c');
    });

    test('^ 与 \$ 按行匹配（multiLine）', () {
      const options = ChatAdvancedOptions(
        cleanEnabled: true,
        cleanPattern: r'^【.*?】\s*',
      );
      expect(
        options.cleanReply('【标题】\n正文\n【注】'),
        '正文',
      );
    });

    test('未启用或规则无效时原样返回，不做 trim', () {
      const disabled = ChatAdvancedOptions(
        cleanPattern: r'（[^）]*）',
      );
      expect(disabled.cleanReply('（笑） 你好 '), '（笑） 你好 ');

      const invalid = ChatAdvancedOptions(
        cleanEnabled: true,
        cleanPattern: '[',
      );
      expect(invalid.hasActiveCleanRule, isFalse);
      expect(invalid.cleanReply(' 你好 '), ' 你好 ');
    });

    test('cleanReplies 丢弃清洗后为空的消息', () {
      const options = ChatAdvancedOptions(
        cleanEnabled: true,
        cleanPattern: r'（[^）]*）',
      );
      expect(
        options.cleanReplies(['（笑）哈哈哈', '（笑）', '（点头）好']),
        ['哈哈哈', '好'],
      );
    });

    test('未启用时 cleanReplies 返回原列表', () {
      const options = ChatAdvancedOptions(cleanPattern: r'.*');
      final messages = ['a', 'b'];
      expect(identical(options.cleanReplies(messages), messages), isTrue);
    });
  });
}
