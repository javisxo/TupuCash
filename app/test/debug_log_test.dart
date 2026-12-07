import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tupucash/core/debug_log.dart';
import 'package:tupucash/ui/debug_log_ui.dart' show githubIssueUri;

/// El registro describe los fallos de la base sin datos: código, operación, tipo de orden y tabla.
void main() {
  test('un fallo de SQLite se describe sin los valores', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    db.execute('CREATE TABLE prefs (key TEXT PRIMARY KEY, value TEXT)');
    db.execute("INSERT INTO prefs VALUES ('k', 'secreto')");
    Object? error;
    try {
      db.execute("INSERT INTO prefs VALUES ('k', 'otro secreto')");
    } catch (e) {
      error = e;
    }
    final d = DebugLog.describe(error!);
    expect(d, contains('SqliteException 1555'), reason: 'clave repetida');
    expect(d, contains('INSERT prefs'));
    expect(d, isNot(contains('secreto')));
    expect(DebugLog.describe(StateError('x')), 'StateError');
  });

  test('los errores llevan la marca ERROR y el informe solo sale si hay alguno nuevo', () {
    DebugLog.add('sync', 'todo bien');
    final since = DebugLog.lines.last.substring(0, 19);
    expect(DebugLog.errorReport(since), isNull);
    DebugLog.error('fondo', StateError('dato privado'));
    expect(DebugLog.lines.last, contains('ERROR StateError'));
    expect(DebugLog.lines.last, isNot(contains('dato privado')));
    expect(DebugLog.errorReport(null), isNotNull);
  });

  test('el aviso de GitHub cabe en la dirección aunque el registro sea largo', () {
    final uri = githubIssueUri({'App': 'TupuCash 0.9.4'}, [for (var i = 0; i < 400; i++) '2026-12-07T15:38:12 sync    línea número $i']);
    expect(uri.host, 'github.com');
    expect(uri.toString().length, lessThan(7000));
    expect(uri.queryParameters['body'], contains('línea número 399'), reason: 'se quedan las últimas');
  });
}
