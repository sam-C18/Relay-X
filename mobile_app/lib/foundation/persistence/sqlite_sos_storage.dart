import 'dart:convert';

import 'package:path/path.dart' as paths;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common/sqlite_api.dart';

import '../contracts/sos_protocol.dart';

enum AcceptSosResult { accepted, duplicate }

/// One durable record waiting for an explicit backend upload attempt.
class BackendSyncOutboxItem {
  const BackendSyncOutboxItem({
    required this.message,
    required this.attemptCount,
    required this.nextAttemptAt,
    required this.lastErrorCode,
    required this.enqueuedAt,
  });

  final SosEnvelope message;
  final int attemptCount;
  final DateTime? nextAttemptAt;
  final String? lastErrorCode;
  final DateTime enqueuedAt;
}

/// Deduplication metadata API. It owns message identity metadata only.
abstract interface class MessageStore {
  Future<bool> hasSeenMessage(String messageId);
  Future<String?> backendSyncStatus(String messageId);
}

/// Backend payload and retry ownership, kept independent of peer delivery.
abstract interface class BackendSyncOutbox {
  Future<List<BackendSyncOutboxItem>> getAll({int limit = 100});
  Future<List<BackendSyncOutboxItem>> getPending(
      {DateTime? now, int limit = 50});
  Future<bool> recordRetry(
    String messageId, {
    required DateTime nextAttemptAt,
    String? errorCode,
  });
}

class SqliteMessageStore implements MessageStore {
  SqliteMessageStore._(this._database);

  final Database _database;

  @override
  Future<bool> hasSeenMessage(String messageId) async {
    final rows = await _database.rawQuery(
      'SELECT COUNT(*) AS count FROM seen_messages WHERE message_id = ?',
      [messageId],
    );
    return rows.single['count'] == 1;
  }

  @override
  Future<String?> backendSyncStatus(String messageId) async {
    final rows = await _database.query(
      'seen_messages',
      columns: ['backend_sync_status'],
      where: 'message_id = ?',
      whereArgs: [messageId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['backend_sync_status'] as String;
  }
}

class SqliteBackendSyncOutbox implements BackendSyncOutbox {
  SqliteBackendSyncOutbox._(this._database);

  final Database _database;
  final JsonSosPayloadCodec _codec = const JsonSosPayloadCodec();

  @override
  Future<List<BackendSyncOutboxItem>> getAll({int limit = 100}) async {
    if (limit <= 0) throw ArgumentError.value(limit, 'limit');
    final rows = await _database.query(
      'backend_sync_outbox',
      orderBy: 'enqueued_at, message_id',
      limit: limit,
    );
    return _decodeRows(rows);
  }

  @override
  Future<List<BackendSyncOutboxItem>> getPending({
    DateTime? now,
    int limit = 50,
  }) async {
    if (limit <= 0) throw ArgumentError.value(limit, 'limit');
    final current = (now ?? DateTime.now()).toUtc().toIso8601String();
    final rows = await _database.rawQuery(
      '''SELECT payload_json, attempt_count, next_attempt_at, last_error_code, enqueued_at
         FROM backend_sync_outbox
         WHERE next_attempt_at IS NULL OR next_attempt_at <= ?
         ORDER BY enqueued_at, message_id LIMIT ?''',
      [current, limit],
    );
    return _decodeRows(rows);
  }

  List<BackendSyncOutboxItem> _decodeRows(List<Map<String, Object?>> rows) {
    return rows.map((row) {
      final payload = utf8.encode(row['payload_json']! as String);
      return BackendSyncOutboxItem(
        message: _codec.decode(payload),
        attemptCount: row['attempt_count']! as int,
        nextAttemptAt: row['next_attempt_at'] == null
            ? null
            : DateTime.parse(row['next_attempt_at']! as String).toUtc(),
        lastErrorCode: row['last_error_code'] as String?,
        enqueuedAt: DateTime.parse(row['enqueued_at']! as String).toUtc(),
      );
    }).toList(growable: false);
  }

  @override
  Future<bool> recordRetry(
    String messageId, {
    required DateTime nextAttemptAt,
    String? errorCode,
  }) async {
    return _database.transaction((transaction) async {
      final updated = await transaction.rawUpdate(
        '''UPDATE backend_sync_outbox
           SET attempt_count = attempt_count + 1, next_attempt_at = ?, last_error_code = ?
           WHERE message_id = ?''',
        [nextAttemptAt.toUtc().toIso8601String(), errorCode, messageId],
      );
      if (updated == 0) return false;
      await transaction.update(
        'seen_messages',
        {'backend_sync_status': 'queued'},
        where: 'message_id = ?',
        whereArgs: [messageId],
      );
      return true;
    });
  }
}

/// Durable local acceptance and backend-sync outbox storage.
///
/// Peer/link delivery state is deliberately outside this store. Seen-message
/// metadata survives backend acknowledgement so old frames remain deduped.
class SqliteSosStorage implements BackendSyncQueue {
  SqliteSosStorage._(this._database)
      : messages = SqliteMessageStore._(_database),
        outbox = SqliteBackendSyncOutbox._(_database);

  static const schemaVersion = 3;
  static const _backendStatuses = {
    'pending',
    'queued',
    'syncing',
    'duplicate',
    'delivered_to_backend',
    'failed',
    'expired',
  };

  final Database _database;
  final JsonSosPayloadCodec _codec = const JsonSosPayloadCodec();
  final MessageStore messages;
  final BackendSyncOutbox outbox;

  /// Opens the app database. [version] exists to support controlled migration
  /// tests and should be omitted by application composition.
  static Future<SqliteSosStorage> open({
    String? databasePath,
    DatabaseFactory? databaseFactory,
    int version = schemaVersion,
    Future<void> Function(Database database)? afterOpen,
  }) async {
    if (version < 1 || version > schemaVersion) {
      throw ArgumentError.value(version, 'version', 'Unsupported schema');
    }
    final factory = databaseFactory ?? sqflite.databaseFactory;
    final path = databasePath ??
        paths.join(await sqflite.getDatabasesPath(), 'relayx_sos.db');
    final database = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: version,
        onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, createdVersion) => _createSchema(db, createdVersion),
        onUpgrade: _upgradeSchema,
      ),
    );
    try {
      await afterOpen?.call(database);
    } catch (_) {
      await database.close();
      rethrow;
    }
    return SqliteSosStorage._(database);
  }

  static Future<void> _createSchema(Database db, int version) async {
    await db.execute('''
      CREATE TABLE seen_messages (
        message_id TEXT PRIMARY KEY NOT NULL,
        origin_id TEXT NOT NULL,
        nonce TEXT NOT NULL,
        created_at TEXT NOT NULL,
        expires_at TEXT NOT NULL,
        accepted_at TEXT NOT NULL,
        backend_sync_status TEXT NOT NULL
          CHECK (backend_sync_status IN (${_backendStatuses.map((s) => "'$s'").join(', ')}))
      )
    ''');
    await db.execute('''
      CREATE TABLE backend_sync_outbox (
        message_id TEXT PRIMARY KEY NOT NULL
          REFERENCES seen_messages(message_id) ON DELETE CASCADE,
        payload_json TEXT NOT NULL,
        attempt_count INTEGER NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
        next_attempt_at TEXT,
        last_error_code TEXT,
        enqueued_at TEXT NOT NULL
      )
    ''');
    if (version >= 2) await _createQueueIndex(db);
    if (version >= 3) await _createReplayIndex(db);
  }

  static Future<void> _upgradeSchema(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2 && newVersion >= 2) await _createQueueIndex(db);
    if (oldVersion < 3 && newVersion >= 3) {
      final columns = await db.rawQuery('PRAGMA table_info(seen_messages)');
      if (!columns.any((column) => column['name'] == 'nonce')) {
        await db.execute(
          "ALTER TABLE seen_messages ADD COLUMN nonce TEXT NOT NULL DEFAULT ''",
        );
        await db.execute(
          "UPDATE seen_messages SET nonce = message_id WHERE nonce = ''",
        );
      }
      final queuedRows = await db.query(
        'backend_sync_outbox',
        columns: ['message_id', 'payload_json'],
      );
      for (final row in queuedRows) {
        final payload = jsonDecode(row['payload_json']! as String);
        if (payload is Map && payload['schemaVersion'] == '1.1') continue;
        final messageId = row['message_id']! as String;
        await db.update(
          'seen_messages',
          {'backend_sync_status': 'expired'},
          where: 'message_id = ?',
          whereArgs: [messageId],
        );
        await db.delete(
          'backend_sync_outbox',
          where: 'message_id = ?',
          whereArgs: [messageId],
        );
      }
      await _createReplayIndex(db);
    }
  }

  static Future<void> _createQueueIndex(DatabaseExecutor db) => db.execute(
        'CREATE INDEX idx_backend_sync_outbox_next_attempt_at '
        'ON backend_sync_outbox(next_attempt_at, enqueued_at)',
      );

  static Future<void> _createReplayIndex(DatabaseExecutor db) => db.execute(
        'CREATE UNIQUE INDEX idx_seen_messages_origin_nonce '
        'ON seen_messages(origin_id, nonce)',
      );

  /// Inserts deduplication metadata and its canonical v1 sync payload in one
  /// transaction. A duplicate is an idempotent no-op.
  Future<AcceptSosResult> acceptMessage(
    SosEnvelope message, {
    DateTime? acceptedAt,
  }) async {
    final payload = _codec.encode(message);
    // Validate our serialized representation before touching the transaction.
    _codec.decode(payload);
    final now = (acceptedAt ?? DateTime.now()).toUtc().toIso8601String();
    return _database.transaction((transaction) async {
      await transaction.rawDelete(
        '''DELETE FROM seen_messages
           WHERE expires_at <= ?
             AND message_id NOT IN (SELECT message_id FROM backend_sync_outbox)''',
        [now],
      );
      await transaction.rawInsert(
        '''INSERT OR IGNORE INTO seen_messages
           (message_id, origin_id, nonce, created_at, expires_at, accepted_at, backend_sync_status)
           VALUES (?, ?, ?, ?, ?, ?, 'queued')''',
        [
          message.messageId,
          message.originId,
          message.nonce,
          message.createdAt.toUtc().toIso8601String(),
          message.expiresAt.toUtc().toIso8601String(),
          now,
        ],
      );
      final changes = await transaction.rawQuery('SELECT changes()');
      final inserted = (changes.single.values.single as int) == 1;
      if (!inserted) return AcceptSosResult.duplicate;

      await transaction.insert('backend_sync_outbox', {
        'message_id': message.messageId,
        'payload_json': utf8.decode(payload),
        'attempt_count': 0,
        'next_attempt_at': null,
        'last_error_code': null,
        'enqueued_at': now,
      });
      return AcceptSosResult.accepted;
    });
  }

  /// Satisfies the application queue contract; acceptance and payload enqueue
  /// remain one transaction, while duplicate IDs are safely ignored.
  @override
  Future<BackendSyncEnqueueResult> enqueue(SosEnvelope message) async {
    final result = await acceptMessage(message);
    return result == AcceptSosResult.accepted
        ? BackendSyncEnqueueResult.queued
        : BackendSyncEnqueueResult.duplicate;
  }

  /// Removes the queued payload after backend acknowledgement, retaining the
  /// seen row and recording the backend's idempotent result.
  Future<bool> acknowledgeBackendSync(
    String messageId, {
    required bool duplicate,
  }) async {
    final status = duplicate ? 'duplicate' : 'delivered_to_backend';
    return _database.transaction((transaction) async {
      final updated = await transaction.update(
        'seen_messages',
        {'backend_sync_status': status},
        where: 'message_id = ?',
        whereArgs: [messageId],
      );
      if (updated == 0) return false;
      await transaction.delete(
        'backend_sync_outbox',
        where: 'message_id = ?',
        whereArgs: [messageId],
      );
      return true;
    });
  }

  Future<bool> expireBackendSync(String messageId) async =>
      _database.transaction((transaction) async {
        final updated = await transaction.update(
          'seen_messages',
          {'backend_sync_status': 'expired'},
          where: 'message_id = ?',
          whereArgs: [messageId],
        );
        if (updated == 0) return false;
        await transaction.delete(
          'backend_sync_outbox',
          where: 'message_id = ?',
          whereArgs: [messageId],
        );
        return true;
      });

  Future<void> close() => _database.close();
}
