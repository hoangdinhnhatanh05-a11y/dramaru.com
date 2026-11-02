import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:phim_ngan_ai/src/service/progress_queue.dart';

void main() {
  WatchProgress progress(int second) => WatchProgress(
      'drama', 2, second, DateTime.utc(2026, 11, 1, 10, 0, second));
  test('offline progress survives restart and is sent once after reconnect',
      () async {
    Map<String, dynamic> disk = {};
    final sent = <int>[];
    var offline = true;
    Future<void> send(String owner, WatchProgress p) async {
      if (offline) throw StateError('offline');
      sent.add(p.seconds);
    }

    final q = ProgressQueue(
        send: send,
        persist: (s) async {
          disk = s;
        });
    await q.bind('A');
    await q.enqueue('A', progress(20));
    await q.flush();
    expect(sent, isEmpty);
    final restored = ProgressQueue(
        send: send,
        persist: (s) async {
          disk = s;
        });
    await restored.bind('A', restored: disk);
    offline = false;
    await restored.flush();
    await restored.flush();
    expect(sent, [20]);
    expect(restored.pending('drama'), isNull);
  });
  test('a newer position is retained while the earlier request is in flight',
      () async {
    final gate = Completer<void>();
    final sent = <int>[];
    final q = ProgressQueue(
        send: (_, p) async {
          sent.add(p.seconds);
          if (sent.length == 1) await gate.future;
        },
        persist: (_) async {});
    await q.bind('A');
    await q.enqueue('A', progress(20));
    final flush = q.flush();
    await q.enqueue('A', progress(10));
    gate.complete();
    await flush;
    expect(sent, [20, 10]);
  });
  test(
      'account switch drops old pending writes and ignores late acknowledgements',
      () async {
    final gate = Completer<void>();
    final sent = <String>[];
    Map<String, dynamic> disk = {};
    final q = ProgressQueue(send: (owner, p) async {
      sent.add('$owner:${p.seconds}');
      if (owner == 'A') await gate.future;
    }, persist: (s) async {
      disk = s;
    });
    await q.bind('A');
    await q.enqueue('A', progress(20));
    final old = q.flush();
    await q.bind('B');
    await q.enqueue('A', progress(30));
    await q.enqueue('B', progress(5));
    await q.flush();
    gate.complete();
    await old;
    expect(sent, ['A:20', 'B:5']);
    expect(disk['owner'], 'B');
    expect(q.pending('drama'), isNull);
  });
  test('another account cannot restore saved offline viewing history',
      () async {
    final q = ProgressQueue(send: (_, __) async {}, persist: (_) async {});
    await q.bind('B', restored: {
      'owner': 'A',
      'items': [progress(20).toJson()]
    });
    expect(q.pending('drama'), isNull);
  });
}
