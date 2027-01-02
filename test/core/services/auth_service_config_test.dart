/*
 * File: auth_service_config_test.dart
 * Description: Regression test ensuring login fails with a clear configuration message when dotenv has not been loaded.
 */

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/services/auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('login reports missing SCRIPT_URL without NotInitializedError',
      () async {
    expect(dotenv.isInitialized, isFalse);
    expect(AppConstants.scriptUrl, isEmpty);
    expect(AppConstants.hasValidScriptUrl, isFalse);

    final result = await AuthService.instance.login('user@example.com', 'pw');

    expect(result['success'], isFalse);
    expect(result['message'], contains('not configured'));
    expect(result['message'], isNot(contains('NotInitializedError')));
  });
}
