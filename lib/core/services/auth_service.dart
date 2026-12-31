/*
 * File: auth_service.dart
 * Description: Handles authentication via Google Apps Script and secure storage token management.
 */

import 'package:dio/dio.dart';
import '../constants/app_constants.dart';
import '../utils/app_logger.dart';
import '../utils/secure_storage.dart';
import 'service_locator.dart';

/// Handles authentication via Google Apps Script.
class AuthService {
  static final AuthService instance = AuthService._();
  AuthService._();

  final _storage = SecureStorage.instance;
  final _dio = Dio();
  String? _cachedEmail;

  static const String _notConfiguredMessage =
      'Login is not configured. Set SCRIPT_URL in .env or build with '
      '--dart-define=SCRIPT_URL=https://your-script-url/exec';

  Future<Map<String, dynamic>> login(String email, String password) async {
    if (!AppConstants.hasValidScriptUrl) {
      return {'success': false, 'message': _notConfiguredMessage};
    }
    try {
      final res = await _dio.get(
        AppConstants.scriptUrl,
        queryParameters: {
          'action': 'login',
          'email': email,
          'password': password,
        },
      );

      if (res.data['success'] == true) {
        _cachedEmail = email;
        await _storage.write(
            key: AppConstants.keyBotToken, value: res.data['bot_token']);
        await _storage.write(
            key: AppConstants.keyChannelId, value: res.data['channel_id']);
        await _storage.write(key: AppConstants.keyEmail, value: email);
      }

      return res.data as Map<String, dynamic>;
    } catch (e) {
      AppLogger.w('Auth request failed: $e',
          tag: 'AuthService', error: e, stackTrace: StackTrace.current);
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  Future<Map<String, dynamic>> register(
    String email,
    String password,
    String botToken,
    String channelId,
  ) async {
    if (!AppConstants.hasValidScriptUrl) {
      return {'success': false, 'message': _notConfiguredMessage};
    }
    try {
      final res = await _dio.get(
        AppConstants.scriptUrl,
        queryParameters: {
          'action': 'register',
          'email': email,
          'password': password,
          'bot_token': botToken,
          'channel_id': channelId,
        },
      );
      if (res.data['success'] == true) {
        _cachedEmail = email;
        await _storage.write(key: AppConstants.keyBotToken, value: botToken);
        await _storage.write(key: AppConstants.keyChannelId, value: channelId);
        await _storage.write(key: AppConstants.keyEmail, value: email);
      }
      return res.data as Map<String, dynamic>;
    } catch (e) {
      AppLogger.w('Auth request failed: $e',
          tag: 'AuthService', error: e, stackTrace: StackTrace.current);
      return {'success': false, 'message': 'Network error: $e'};
    }
  }

  Future<bool> isLoggedIn() async {
    final token = await _storage.read(key: AppConstants.keyBotToken);
    return token != null && token.isNotEmpty;
  }

  Future<void> logout() async {
    _cachedEmail = null;
    try {
      await ServiceLocator.instance.reset();
    } catch (e) {
      AppLogger.w('Service reset during logout failed: $e', tag: 'AuthService');
    } finally {
      await _storage.deleteAll();
    }
  }

  Future<String?> getToken() async =>
      _storage.read(key: AppConstants.keyBotToken);
  Future<String?> getChannelId() async =>
      _storage.read(key: AppConstants.keyChannelId);
  Future<String?> getEmail() async {
    if (_cachedEmail != null && _cachedEmail!.isNotEmpty) {
      return _cachedEmail;
    }
    _cachedEmail = await _storage.read(key: AppConstants.keyEmail);
    return _cachedEmail;
  }
}
