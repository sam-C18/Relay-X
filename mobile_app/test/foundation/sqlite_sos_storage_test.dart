import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as paths;
import 'package:signallost/foundation/contracts/sos_protocol.dart';
import 'package:signallost/foundation/persistence/sqlite_sos_storage.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;
  late String databasePath;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('relayx_sqlite_test_');
    databasePath = paths.join(directory.path, 'sos.db');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  Future<SqliteSosStorage> openStore({
    int version = SqliteSosStorage.schemaVersion,
    Future<void> Function(Database database)? afterOpen,
  }) =>
      SqliteSosStorage.open(
        databasePath: databasePath,
        databaseFactory: databaseFactoryFfi,
        version: version,
        afterOpen: afterOpen,
      );

  test('initializes versioned tables and foreign key', () async {
    final store = await openStore();
    final db = databaseFactoryFfi;
    final opened = await db.openDatabase(databasePath);
    expect(
        (await opened.rawQuery('PRAGMA user_version')).single.values.single, 3);
    expect(await opened.query('seen_messages'), isEmpty);
    expect(await opened.query('backend_sync_outbox'), isEmpty);
    expect(
        await opened.rawQuery('PRAGMA foreign_key_list(backend_sync_outbox)'),
        isNotEmpty);
    await opened.close();
    await store.close();
  });

  test('upgrades v1 and preserves existing rows', () async {
    final v1 = await openStore(version: 1);
    final message = _message('SOS-migration');
    await v1.acceptMessage(message);
    await v1.close();

    final upgraded = await openStore();
    expect(await upgraded.messages.hasSeenMessage(message.messageId), isTrue);
    expect((await upgraded.outbox.getPending()).single.message.toJson(),
        message.toJson());
    final opened = await databaseFactoryFfi.openDatabase(databasePath);
    expect(
      await opened.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' "
        "AND name = 'idx_backend_sync_outbox_next_attempt_at'",
      ),
      hasLength(1),
    );
    await opened.close();
    await upgraded.close();
  });

  test('duplicate acceptance is idempotent', () async {
    final store = await openStore();
    final message = _message('SOS-duplicate');
    expect(await store.acceptMessage(message), AcceptSosResult.accepted);
    expect(await store.acceptMessage(message), AcceptSosResult.duplicate);
    expect(await store.outbox.getPending(), hasLength(1));
    expect(await store.messages.hasSeenMessage(message.messageId), isTrue);
    await store.close();
  });

  test('outbox failure rolls back seen-message insertion', () async {
    final store = await openStore(afterOpen: (database) async {
      await database.execute('''
        CREATE TRIGGER reject_outbox BEFORE INSERT ON backend_sync_outbox
        BEGIN SELECT RAISE(ABORT, 'injected outbox failure'); END
      ''');
    });
    final message = _message('SOS-rollback');
    await expectLater(store.acceptMessage(message), throwsA(isA<Exception>()));
    expect(await store.messages.hasSeenMessage(message.messageId), isFalse);
    expect(await store.outbox.getPending(), isEmpty);
    await store.close();
  });

  test('concurrent duplicate accepts create exactly one outbox entry',
      () async {
    final store = await openStore();
    final message = _message('SOS-concurrent');
    final results = await Future.wait([
      store.acceptMessage(message),
      store.acceptMessage(message),
    ]);
    expect(results.where((r) => r == AcceptSosResult.accepted), hasLength(1));
    expect(results.where((r) => r == AcceptSosResult.duplicate), hasLength(1));
    expect(await store.outbox.getPending(), hasLength(1));
    await store.close();
  });

  test('payload and retry metadata recover after reopening database', () async {
    final store = await openStore();
    final message = _message('SOS-restart');
    await store.acceptMessage(message);
    final retryAt = DateTime.utc(2026, 8, 1, 12);
    expect(
      await store.outbox.recordRetry(message.messageId,
          nextAttemptAt: retryAt, errorCode: 'timeout'),
      isTrue,
    );
    expect(await store.outbox.getPending(now: DateTime.utc(2026, 8, 1, 11)),
        isEmpty);
    expect(await store.outbox.getAll(), hasLength(1));
    await store.close();

    final reopened = await openStore();
    final item = (await reopened.outbox.getPending(now: retryAt)).single;
    expect(item.message.toJson(), message.toJson());
    expect(item.message.messageId, message.messageId);
    expect(item.message.originId, message.originId);
    expect(item.message.createdAt, message.createdAt);
    expect(item.message.expiresAt, message.expiresAt);
    expect(item.attemptCount, 1);
    expect(item.nextAttemptAt, retryAt);
    expect(item.lastErrorCode, 'timeout');
    await reopened.close();
  });

  test('acknowledgement clears outbox and retains dedup metadata', () async {
    final store = await openStore();
    final message = _message('SOS-ack');
    final backendDuplicate = _message('SOS-ack-duplicate');
    await store.acceptMessage(message);
    await store.acceptMessage(backendDuplicate);
    expect(
      await store.acknowledgeBackendSync(message.messageId, duplicate: false),
      isTrue,
    );
    expect(
      await store.acknowledgeBackendSync(backendDuplicate.messageId,
          duplicate: true),
      isTrue,
    );
    expect(await store.outbox.getPending(), isEmpty);
    expect(await store.messages.hasSeenMessage(message.messageId), isTrue);
    expect(await store.messages.backendSyncStatus(message.messageId),
        'delivered_to_backend');
    expect(await store.messages.hasSeenMessage(backendDuplicate.messageId),
        isTrue);
    expect(await store.messages.backendSyncStatus(backendDuplicate.messageId),
        'duplicate');
    expect(
      await store.acknowledgeBackendSync(message.messageId, duplicate: false),
      isTrue,
    );
    expect(await store.messages.backendSyncStatus(message.messageId),
        'delivered_to_backend');
    await store.close();
  });
}

SosEnvelope _message(String messageId) => SosEnvelope(
      messageId: messageId,
      originId: 'e0a32b5c-2d01-4e12-a397-61ec2c42c18f',
      createdAt: DateTime.utc(2026, 7, 1, 9),
      expiresAt: DateTime.utc(2026, 7, 1, 9, 7),
      ttlSeconds: 420,
      hopCount: 2,
      hopLimit: 10,
      payload: const {
        'location': {
          'latitude': 12.5,
          'longitude': 77.5,
          'accuracyMeters': 4.2,
          'altitudeMeters': 900.0,
        },
      },
    );
