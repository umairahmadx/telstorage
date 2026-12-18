/*
 * File: telegram_exceptions.dart
 * Description: Domain exceptions thrown for Telegram authentication and permission failures.
 */

/// Exception thrown when Telegram returns HTTP 401 Unauthorized (token revoked/invalid).
class TelegramAuthException implements Exception {
  final String message;
  TelegramAuthException(
      [this.message =
          'Telegram bot token is invalid or has been revoked (HTTP 401).']);

  @override
  String toString() => 'TelegramAuthException: $message';
}

/// Exception thrown when Telegram returns 400 Bad Request indicating missing admin permissions.
class TelegramPermissionException implements Exception {
  final String message;
  TelegramPermissionException(
      [this.message =
          'Bot needs admin permissions to perform this operation.']);
  @override
  String toString() => 'TelegramPermissionException: $message';
}
