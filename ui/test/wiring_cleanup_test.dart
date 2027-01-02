import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String path) => File(path).readAsStringSync();

void main() {
  test('LoginActivity 不再读取/声明 EXTRA_URL, 保留默认 LOGIN_URL', () {
    final source = _src(
      'android/app/src/main/kotlin/com/minincm/minincm/LoginActivity.kt',
    );
    expect(source.contains('EXTRA_URL'), isFalse);
    expect(source.contains('LOGIN_URL'), isTrue);
  });

  test('设备入口共用租约', () {
    for (final script in ['androidtest', 'notif-slots', 'shot', 'uix']) {
      expect(_src('../tools/devui/$script'), contains('ncm_lease'));
    }
  });
}
