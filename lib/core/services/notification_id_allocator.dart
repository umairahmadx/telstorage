/*
 * File: notification_id_allocator.dart
 * Description: Allocates unique 32-bit ids for completion notifications.
 */

int _lastCompletionNotificationId = 0;

/// Returns a 32-bit notification id that stays unique for same-second posts.
int nextCompletionNotificationId() {
  var id = (DateTime.now().millisecondsSinceEpoch ~/ 1000) & 0x3fffffff;
  if (id <= _lastCompletionNotificationId) {
    id = _lastCompletionNotificationId + 1;
    if (id > 0x7fffffff) id = 1;
  }
  _lastCompletionNotificationId = id;
  return id;
}
