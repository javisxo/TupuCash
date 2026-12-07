import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';
import 'package:tupucash_core/tupucash_core.dart';

import 'auth.dart' show newId;

/// Un usuario del servidor.
class User {
  final String id, username, displayName;
  final bool isAdmin;
  final int? disabledAt;
  const User(this.id, this.username, this.displayName, this.isAdmin, this.disabledAt);
  Map<String, Object?> toJson() => {'id': id, 'username': username, 'displayName': displayName, 'isAdmin': isAdmin, 'disabled': disabledAt != null};
}

/// Un dispositivo con sesión iniciada.
class Device {
  final String id, userId, name, platform;
  final int createdAt;
  final int? lastSeenAt, revokedAt;
  const Device(this.id, this.userId, this.name, this.platform, this.createdAt, this.lastSeenAt, this.revokedAt);
  Map<String, Object?> toJson() =>
      {'id': id, 'name': name, 'platform': platform, 'createdAt': createdAt, 'lastSeenAt': lastSeenAt, 'revoked': revokedAt != null};
}

/// Base de datos del servidor (SQLite): usuarios, dispositivos, miembros de cada hucha y las filas sincronizadas.
///
/// Las filas se guardan como documentos (`data`, `clock` en JSON) por alcance (hucha o usuario), tabla e id: el
/// servidor no conoce las tablas de la app. `seq` ordena los cambios para que cada dispositivo pida solo lo nuevo.
class Store {
  final Database db;
  Store(this.db) {
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('PRAGMA synchronous = NORMAL');
    db.execute('PRAGMA busy_timeout = 5000');
    _migrate();
  }

  factory Store.open(String path) => Store(sqlite3.open(path));
  factory Store.memory() => Store(sqlite3.openInMemory());

  static const schemaVersion = 2;

  void _migrate() {
    final v = db.select('PRAGMA user_version').first.values.first as int;
    if (v < 1) {
      db.execute('''
        CREATE TABLE users (
          id TEXT PRIMARY KEY, username TEXT NOT NULL UNIQUE COLLATE NOCASE, display_name TEXT NOT NULL DEFAULT '',
          password_hash TEXT NOT NULL, is_admin INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, disabled_at INTEGER
        );
        CREATE TABLE devices (
          id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id), name TEXT NOT NULL DEFAULT '',
          platform TEXT NOT NULL DEFAULT '', token_hash TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL,
          last_seen_at INTEGER, revoked_at INTEGER
        );
        CREATE TABLE members (
          jar_id TEXT NOT NULL, user_id TEXT NOT NULL REFERENCES users(id), role TEXT NOT NULL, created_at INTEGER NOT NULL,
          PRIMARY KEY (jar_id, user_id)
        );
        CREATE TABLE rows (
          scope TEXT NOT NULL, tbl TEXT NOT NULL, id TEXT NOT NULL, data TEXT NOT NULL, clock TEXT NOT NULL,
          seq INTEGER NOT NULL, updated_at INTEGER NOT NULL, PRIMARY KEY (scope, tbl, id)
        );
        CREATE INDEX rows_scope_seq ON rows(scope, seq);
        CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        INSERT INTO meta VALUES ('seq', '0');
      ''');
      db.execute('PRAGMA user_version = 1');
    }
    if (v < 2) {
      // Registros de errores que envían las apps (anónimos: sin importes, nombres ni notas).
      db.execute('''
        CREATE TABLE client_logs (
          id TEXT PRIMARY KEY, user_id TEXT NOT NULL, device_id TEXT NOT NULL, received_at INTEGER NOT NULL,
          app_version TEXT NOT NULL DEFAULT '', platform TEXT NOT NULL DEFAULT '', errors INTEGER NOT NULL DEFAULT 0,
          lines TEXT NOT NULL
        );
        CREATE INDEX client_logs_device ON client_logs(device_id, received_at);
      ''');
      db.execute('PRAGMA user_version = 2');
    }
    // «Época» de los datos: cambia al recuperar una copia, para que los dispositivos lo noten y vuelvan a subir lo suyo.
    db.execute("INSERT OR IGNORE INTO meta (key, value) VALUES ('epoch', ?)", [newId()]);
    // Identificador fijo del servidor: con él la app sabe que otra dirección (VPN, dominio…) es el mismo servidor.
    db.execute("INSERT OR IGNORE INTO meta (key, value) VALUES ('server_id', ?)", [newId()]);
  }

  String get serverId => db.select("SELECT value FROM meta WHERE key = 'server_id'").first['value'] as String;

  String get epoch => db.select("SELECT value FROM meta WHERE key = 'epoch'").first['value'] as String;

  void close() {
    for (final st in [_selRow, _putRow, _since]) {
      try {
        st.close();
      } catch (_) {}
    }
    db.close();
  }

  /// Contador de orden dentro de la transacción en curso: se lee una vez y se guarda una vez al confirmar (no dos
  /// sentencias por fila).
  int? _txSeq;
  bool _seqDirty = false;

  T transaction<T>(T Function() f) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final r = f();
      if (_seqDirty) db.execute("UPDATE meta SET value = ? WHERE key = 'seq'", ['$_txSeq']);
      db.execute('COMMIT');
      return r;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      _txSeq = null;
      _seqDirty = false;
    }
  }

  // Sentencias preparadas una vez y reutilizadas (las de cada fila sincronizada).
  late final PreparedStatement _selRow = db.prepare('SELECT data, clock FROM rows WHERE scope = ? AND tbl = ? AND id = ?');
  late final PreparedStatement _putRow =
      db.prepare('INSERT OR REPLACE INTO rows (scope, tbl, id, data, clock, seq, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)');
  late final PreparedStatement _since =
      db.prepare('SELECT tbl, id, data, clock, seq FROM rows WHERE scope = ? AND seq > ? ORDER BY seq LIMIT ?');

  // ───────────── Registros de errores de las apps ─────────────

  /// Cuánto se guardan y cuántos envíos por dispositivo como mucho.
  static const logDays = 90, logsPerDevice = 200;

  void addClientLog(Device d, {required String appVersion, required String platform, required List<String> lines, required int errors}) {
    db.execute(
        'INSERT INTO client_logs (id, user_id, device_id, received_at, app_version, platform, errors, lines) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
        [newId(), d.userId, d.id, _now(), appVersion, platform, errors, lines.join('\n')]);
    db.execute('DELETE FROM client_logs WHERE received_at < ?', [_now() - logDays * 86400000]);
    db.execute('''
      DELETE FROM client_logs WHERE device_id = ? AND id NOT IN (
        SELECT id FROM client_logs WHERE device_id = ? ORDER BY received_at DESC LIMIT ?)''', [d.id, d.id, logsPerDevice]);
  }

  /// Resumen por dispositivo: quién, qué app, cuántos envíos y errores, y el último.
  List<Map<String, Object?>> clientLogDevices() => [
        for (final r in db.select('''
          SELECT l.device_id, d.name AS device, d.platform AS device_platform, u.username, COUNT(*) AS reports,
                 SUM(l.errors) AS errors, MAX(l.received_at) AS last, (SELECT app_version FROM client_logs x
                   WHERE x.device_id = l.device_id ORDER BY received_at DESC LIMIT 1) AS app
          FROM client_logs l LEFT JOIN devices d ON d.id = l.device_id LEFT JOIN users u ON u.id = l.user_id
          GROUP BY l.device_id ORDER BY last DESC'''))
          {
            'deviceId': r['device_id'],
            'device': r['device'] ?? '',
            'platform': r['device_platform'] ?? '',
            'user': r['username'] ?? '',
            'app': r['app'] ?? '',
            'reports': r['reports'],
            'errors': r['errors'] ?? 0,
            'last': r['last'],
          },
      ];

  /// Los envíos de un dispositivo (o de todos), del más nuevo al más viejo.
  List<Map<String, Object?>> clientLogs({String? deviceId, int limit = 20}) => [
        for (final r in db.select(
            'SELECT * FROM client_logs ${deviceId == null ? '' : 'WHERE device_id = ? '}ORDER BY received_at DESC LIMIT ?',
            [?deviceId, limit]))
          {
            'id': r['id'],
            'deviceId': r['device_id'],
            'receivedAt': r['received_at'],
            'app': r['app_version'],
            'platform': r['platform'],
            'errors': r['errors'],
            'lines': (r['lines'] as String).split('\n'),
          },
      ];

  // ───────────── Usuarios y dispositivos ─────────────

  int userCount() => db.select('SELECT COUNT(*) AS n FROM users').first['n'] as int;

  User _user(Row r) => User(r['id'] as String, r['username'] as String, r['display_name'] as String, (r['is_admin'] as int) == 1,
      r['disabled_at'] as int?);

  User? userByName(String username) {
    final r = db.select('SELECT * FROM users WHERE username = ?', [username]);
    return r.isEmpty ? null : _user(r.first);
  }

  User? userById(String id) {
    final r = db.select('SELECT * FROM users WHERE id = ?', [id]);
    return r.isEmpty ? null : _user(r.first);
  }

  String? passwordHashOf(String userId) =>
      db.select('SELECT password_hash FROM users WHERE id = ?', [userId]).firstOrNull?['password_hash'] as String?;

  List<User> users() => [for (final r in db.select('SELECT * FROM users ORDER BY username')) _user(r)];

  void addUser(String id, String username, String passwordHash, {bool admin = false, String displayName = ''}) => db.execute(
      'INSERT INTO users (id, username, display_name, password_hash, is_admin, created_at) VALUES (?, ?, ?, ?, ?, ?)',
      [id, username, displayName, passwordHash, admin ? 1 : 0, _now()]);

  void setPassword(String userId, String hash) => db.execute('UPDATE users SET password_hash = ? WHERE id = ?', [hash, userId]);

  void setDisabled(String userId, bool disabled) {
    db.execute('UPDATE users SET disabled_at = ? WHERE id = ?', [disabled ? _now() : null, userId]);
    if (disabled) db.execute('UPDATE devices SET revoked_at = ? WHERE user_id = ? AND revoked_at IS NULL', [_now(), userId]);
  }

  void addDevice(String id, String userId, String tokenHash, String name, String platform) => db.execute(
      'INSERT INTO devices (id, user_id, name, platform, token_hash, created_at, last_seen_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [id, userId, name, platform, tokenHash, _now(), _now()]);

  /// Dispositivo vigente con ese token (y su usuario activo).
  (Device, User)? deviceByToken(String tokenHash) {
    final r = db.select('''
      SELECT d.*, u.username, u.display_name, u.is_admin, u.disabled_at FROM devices d JOIN users u ON u.id = d.user_id
      WHERE d.token_hash = ? AND d.revoked_at IS NULL AND u.disabled_at IS NULL''', [tokenHash]);
    if (r.isEmpty) return null;
    final x = r.first;
    return (
      Device(x['id'] as String, x['user_id'] as String, x['name'] as String, x['platform'] as String, x['created_at'] as int,
          x['last_seen_at'] as int?, x['revoked_at'] as int?),
      User(x['user_id'] as String, x['username'] as String, x['display_name'] as String, (x['is_admin'] as int) == 1, null),
    );
  }

  void touchDevice(String id) => db.execute('UPDATE devices SET last_seen_at = ? WHERE id = ?', [_now(), id]);

  void revokeDevice(String id) => db.execute('UPDATE devices SET revoked_at = ? WHERE id = ? AND revoked_at IS NULL', [_now(), id]);

  List<Device> devicesOf(String userId) => [
        for (final x in db.select('SELECT * FROM devices WHERE user_id = ? ORDER BY created_at', [userId]))
          Device(x['id'] as String, x['user_id'] as String, x['name'] as String, x['platform'] as String, x['created_at'] as int,
              x['last_seen_at'] as int?, x['revoked_at'] as int?),
      ];

  // ───────────── Huchas y miembros ─────────────

  /// Rol del usuario en la hucha (null si no es miembro). Y si la hucha tiene algún miembro.
  ({String? role, bool exists}) roleIn(String jarId, String userId) {
    final rows = db.select('SELECT user_id, role FROM members WHERE jar_id = ?', [jarId]);
    final mine = rows.where((r) => r['user_id'] == userId).firstOrNull;
    return (role: mine?['role'] as String?, exists: rows.isNotEmpty);
  }

  void addMember(String jarId, String userId, String role) =>
      db.execute('INSERT OR REPLACE INTO members (jar_id, user_id, role, created_at) VALUES (?, ?, ?, ?)', [jarId, userId, role, _now()]);

  List<({String jarId, String role})> jarsOf(String userId) => [
        for (final r in db.select('SELECT jar_id, role FROM members WHERE user_id = ? ORDER BY created_at', [userId]))
          (jarId: r['jar_id'] as String, role: r['role'] as String),
      ];

  // ───────────── Filas sincronizadas ─────────────

  SyncRow? row(String scope, String table, String id) {
    final r = _selRow.select([scope, table, id]);
    if (r.isEmpty) return null;
    return _syncRow(r.first['data'] as String, r.first['clock'] as String);
  }

  static SyncRow _syncRow(String data, String clock) {
    final d = (jsonDecode(data) as Map).cast<String, Object?>();
    return SyncRow(d, unpackClock(clock, d.keys));
  }

  int nextSeq() {
    if (!db.autocommit) {
      _txSeq ??= int.parse(db.select("SELECT value FROM meta WHERE key = 'seq'").first['value'] as String);
      _seqDirty = true;
      return _txSeq = _txSeq! + 1;
    }
    db.execute("UPDATE meta SET value = CAST(value AS INTEGER) + 1 WHERE key = 'seq'");
    return int.parse(db.select("SELECT value FROM meta WHERE key = 'seq'").first['value'] as String);
  }

  void putRow(String scope, String table, String id, SyncRow row, int seq) =>
      _putRow.execute([scope, table, id, jsonEncode(row.data), packClock(row.clock), seq, _now()]);

  /// Cambios de un alcance posteriores a [since], en orden.
  List<SyncChange> changesSince(String scope, int since, int limit) => [
        for (final r in _since.select([scope, since, limit]))
          SyncChange(
            scope: scope,
            table: r['tbl'] as String,
            id: r['id'] as String,
            row: _syncRow(r['data'] as String, r['clock'] as String),
            seq: r['seq'] as int,
          ),
      ];

  int rowCount() => db.select('SELECT COUNT(*) AS n FROM rows').first['n'] as int;

  /// Copia coherente del fichero (aunque se esté usando).
  void backupTo(String path) {
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
    db.execute('VACUUM INTO ?', [path]);
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;
}
