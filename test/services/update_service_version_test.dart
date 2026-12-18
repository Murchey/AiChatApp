import 'package:ai_chat/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UpdateService.isNewerVersion', () {
    test('核心版本按数值比较', () {
      expect(UpdateService.isNewerVersion('1.7.7', '1.7.6'), isTrue);
      expect(UpdateService.isNewerVersion('1.7.6', '1.7.7'), isFalse);
      expect(UpdateService.isNewerVersion('1.10.0', '1.9.9'), isTrue);
      expect(UpdateService.isNewerVersion('1.7.7', '1.7.7'), isFalse);
      expect(UpdateService.isNewerVersion('2.0.0', '1.99.99'), isTrue);
    });

    test('预发布版本低于同核心正式版', () {
      expect(UpdateService.isNewerVersion('1.7.8-beta.1', '1.7.8'), isFalse);
      expect(UpdateService.isNewerVersion('1.7.8', '1.7.8-beta.1'), isTrue);
    });

    test('1.7.8-beta.1 会被 1.7.7 识别为可更新', () {
      expect(UpdateService.isNewerVersion('1.7.8-beta.1', '1.7.7'), isTrue);
      expect(UpdateService.isNewerVersion('1.7.8-beta.1', '1.7.8-beta.1'),
          isFalse);
    });

    test('预发布标识按 SemVer 规则比较', () {
      expect(UpdateService.isNewerVersion('1.7.8-beta.2', '1.7.8-beta.1'),
          isTrue);
      expect(UpdateService.isNewerVersion('1.7.8-beta.10', '1.7.8-beta.2'),
          isTrue);
      expect(UpdateService.isNewerVersion('1.7.8-beta', '1.7.8-beta.1'),
          isFalse);
      expect(UpdateService.isNewerVersion('1.7.8-beta.1', '1.7.8-beta'),
          isTrue);
      expect(UpdateService.isNewerVersion('1.7.8-rc.1', '1.7.8-beta.9'),
          isTrue);
    });

    test('忽略 v 前缀和 build metadata', () {
      expect(UpdateService.isNewerVersion('v1.7.8', '1.7.7'), isTrue);
      expect(UpdateService.isNewerVersion('1.7.8+2', '1.7.8+1'), isFalse);
      expect(UpdateService.isNewerVersion('1.7.8-beta.1+5', '1.7.8-beta.1'),
          isFalse);
    });
  });
}
