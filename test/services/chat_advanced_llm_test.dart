import 'dart:convert';
import 'dart:io';

import 'package:ai_chat/models/chat_advanced_options.dart';
import 'package:ai_chat/providers/api_provider.dart';
import 'package:ai_chat/services/llm_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;
  late List<Map<String, dynamic>> requests;
  late String replyContent;

  setUp(() async {
    final previous = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previous);
    LLMService.thinkingLevel = ModelThinkingLevel.defaultLevel;
    addTearDown(
        () => LLMService.thinkingLevel = ModelThinkingLevel.defaultLevel);
    requests = [];
    replyContent = '["（叹气）你好呀","再见"]';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      requests.add(jsonDecode(body) as Map<String, dynamic>);
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'choices': [
          {
            'message': {'content': replyContent},
            'finish_reason': 'stop',
          }
        ],
        'usage': {
          'prompt_tokens': 5,
          'completion_tokens': 6,
          'total_tokens': 11
        },
      }));
      await request.response.close();
    });
  });

  ApiModel model() => ApiModel(
        id: 'test',
        displayName: 'test',
        modelName: 'test-model',
        apiKey: 'test-key',
        contextLength: 16000,
        baseUrl: 'http://127.0.0.1:${server.port}',
      );

  test('generateMessages 将高级采样参数写入请求并清洗回复', () async {
    const options = ChatAdvancedOptions(
      temperature: 0.4,
      topP: 0.9,
      topK: 20,
      presencePenalty: 0.2,
      frequencyPenalty: 0.1,
      cleanEnabled: true,
      cleanPattern: r'（[^）]*）',
    );
    final result = await generateMessages(
      model: model(),
      systemPrompt: 'sys',
      historyMessages: [
        {'role': 'user', 'content': 'hi'},
      ],
      outputInstruction: 'out',
      advancedOptions: options,
    );
    final body = requests.single;
    expect(body['temperature'], 0.4);
    expect(body['top_p'], 0.9);
    expect(body['top_k'], 20);
    expect(body['presence_penalty'], 0.2);
    expect(body['frequency_penalty'], 0.1);
    expect(result.messages, ['你好呀', '再见']);
  });

  test('默认高级选项保留 temperature 0.9，不发送其它采样字段', () async {
    final result = await generateMessages(
      model: model(),
      systemPrompt: 'sys',
      historyMessages: [
        {'role': 'user', 'content': 'hi'},
      ],
      outputInstruction: 'out',
      advancedOptions: ChatAdvancedOptions.defaults,
    );
    final body = requests.single;
    expect(body['temperature'], 0.9);
    expect(body.containsKey('top_p'), isFalse);
    expect(body.containsKey('top_k'), isFalse);
    expect(result.messages, ['（叹气）你好呀', '再见']);
  });

  test('temperature 为 null 时请求不含 temperature 字段', () async {
    await generateMessages(
      model: model(),
      systemPrompt: 'sys',
      historyMessages: [
        {'role': 'user', 'content': 'hi'},
      ],
      outputInstruction: 'out',
      advancedOptions: const ChatAdvancedOptions(topP: 0.7),
    );
    final body = requests.single;
    expect(body.containsKey('temperature'), isFalse);
    expect(body['top_p'], 0.7);
  });

  test('清洗后为空的消息被丢弃，其余消息保留', () async {
    replyContent = '["（叹气）","好吧（笑）"]';
    final result = await generateMessages(
      model: model(),
      systemPrompt: 'sys',
      historyMessages: [
        {'role': 'user', 'content': 'hi'},
      ],
      outputInstruction: 'out',
      advancedOptions: const ChatAdvancedOptions(
        cleanEnabled: true,
        cleanPattern: r'（[^）]*）',
      ),
    );
    expect(result.messages, ['好吧']);
  });
}
