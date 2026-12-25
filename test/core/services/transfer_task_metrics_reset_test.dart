/*
 * File: transfer_task_metrics_reset_test.dart
 * Description: Regression tests ensuring transfer tasks clear stale error, speed, and ETA when paused or retried.
 */

import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/notification_service.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final queue = TransferQueueService.instance;

  setUp(() {
    NotificationService.setMockInitialized(false);
    queue.clearAll();
  });

  test('pause and retry clear stale error, speed, and ETA', () {
    queue.addTask(TransferTask(
      id: 'task_metrics_1',
      name: 'video.mp4',
      type: TransferType.download,
      sizeMb: 100,
      progress: 0.5,
      status: TransferStatus.downloading,
      speedKbps: 2048,
      eta: '30s',
      addedAt: DateTime.now(),
    ));

    queue.pauseTask('task_metrics_1');
    var task = queue.tasks.firstWhere((t) => t.id == 'task_metrics_1');
    expect(task.status, equals(TransferStatus.paused));
    expect(task.speedKbps, equals(0.0));
    expect(task.eta, isNull);

    queue.updateTask('task_metrics_1',
        status: TransferStatus.failed, error: 'disk full');
    task = queue.tasks.firstWhere((t) => t.id == 'task_metrics_1');
    expect(task.error, equals('disk full'));

    queue.updateTask('task_metrics_1',
        status: TransferStatus.pending, currentStage: 'Waiting in queue…');
    task = queue.tasks.firstWhere((t) => t.id == 'task_metrics_1');
    expect(task.error, isNull);
    expect(task.speedKbps, equals(0.0));
    expect(task.eta, isNull);
  });
}
