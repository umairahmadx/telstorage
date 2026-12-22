/*
 * File: telegram_retry.dart
 * Description: Retry and HTTP 429 flood-wait handling for Telegram Bot API requests.
 */

import 'package:dio/dio.dart';
import '../events/domain_event_bus.dart';
import '../utils/app_logger.dart';
import 'telegram_exceptions.dart';
import 'telegram_rate_limiter.dart';

/// Retries transient network failures up to [maxAttempts]; HTTP 429 flood waits use a separate budget.
Future<T> retryTelegramRequest<T>(
  Future<T> Function() action, {
  int maxAttempts = 3,
  String operationName = 'Telegram operation',
}) async {
  int attempt = 0;
  int rateLimitWaits = 0;
  while (true) {
    try {
      return await action();
    } on TelegramAuthException {
      rethrow;
    } on TelegramPermissionException {
      rethrow;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      if (e.response?.statusCode == 401) {
        AppLogger.e(
            'Telegram bot token invalid/revoked (HTTP 401). Failing fast.',
            tag: 'TelegramService');
        DomainEventBus.instance.fire(AuthTokenRevokedEvent());
        throw TelegramAuthException();
      }

      if (e.response?.statusCode == 429) {
        final retryAfter =
            e.response?.data?['parameters']?['retry_after'] as int? ?? 5;
        TelegramRateLimiter.instance.report429(retryAfter);
        if (rateLimitWaits++ < 5) {
          await Future.delayed(Duration(seconds: retryAfter));
          continue;
        }
      }

      final errorStr = e.error?.toString() ?? '';
      final isTransient = e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.connectionError ||
          errorStr.contains('SocketException') ||
          errorStr.contains('Connection reset') ||
          (e.response?.statusCode != null &&
              e.response!.statusCode! >= 500 &&
              e.response!.statusCode! <= 504);

      if (isTransient && ++attempt < maxAttempts) {
        final delayMs = 1000 * (1 << (attempt - 1));
        AppLogger.w(
          '$operationName transient network error (attempt $attempt/$maxAttempts): $e. Retrying in ${delayMs}ms...',
          tag: 'TelegramService',
        );
        await Future.delayed(Duration(milliseconds: delayMs));
        continue;
      }

      if (e.response != null) {
        final resData = e.response?.data;
        final desc = (resData is Map) ? resData['description'] : null;
        if (desc != null) {
          AppLogger.e(
              'Telegram API HTTP ${e.response?.statusCode} on $operationName: $desc',
              tag: 'TelegramService');
        }
      }
      rethrow;
    } catch (e) {
      if (e.toString().contains('cancelled by user')) rethrow;
      if (++attempt < maxAttempts) {
        final delayMs = 1000 * (1 << (attempt - 1));
        AppLogger.w(
          '$operationName error (attempt $attempt/$maxAttempts): $e. Retrying in ${delayMs}ms...',
          tag: 'TelegramService',
        );
        await Future.delayed(Duration(milliseconds: delayMs));
        continue;
      }
      rethrow;
    }
  }
}
