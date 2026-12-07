import 'dart:async';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'auth.dart' show newId;
import 'store.dart';

/// Copias diarias de la base en `<data>/backups`, guardando las [keep] más recientes.
class Backups {
  final Store store;
  final String dir;
  final int keep;
  Timer? _timer;
  Backups(this.store, this.dir, {this.keep = 14});

  static final _name = RegExp(r'^tupucash-(\d{8}-\d{6})\.sqlite$');

  List<File> list() {
    final d = Directory(dir);
    if (!d.existsSync()) return [];
    return d.listSync().whereType<File>().where((f) => _name.hasMatch(f.uri.pathSegments.last)).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  }

  /// Hace una copia ahora y borra las que sobran. Devuelve la ruta.
  String run() {
    Directory(dir).createSync(recursive: true);
    final n = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    final stamp = '${n.year}${two(n.month)}${two(n.day)}-${two(n.hour)}${two(n.minute)}${two(n.second)}';
    final path = '$dir/tupucash-$stamp.sqlite';
    store.backupTo(path);
    final all = list();
    for (final f in all.take((all.length - keep).clamp(0, all.length))) {
      f.deleteSync();
    }
    return path;
  }

  /// Copia al arrancar si la última tiene más de un día, y luego cada día.
  void schedule() {
    final last = list().lastOrNull;
    if (last == null || DateTime.now().difference(last.lastModifiedSync()) > const Duration(hours: 23)) _safeRun();
    _timer = Timer.periodic(const Duration(hours: 24), (_) => _safeRun());
  }

  void _safeRun() {
    try {
      final p = run();
      stdout.writeln('Copia de seguridad: $p');
    } catch (e) {
      stderr.writeln('No se pudo hacer la copia de seguridad: $e');
    }
  }

  void cancel() => _timer?.cancel();
}

/// Recupera una copia del servidor (con el servidor **parado**): comprueba que es una copia válida, guarda antes lo que
/// hay ahora en `backups/antes-de-recuperar-….sqlite`, quita los ficheros de escrituras pendientes (`-wal`, `-shm`: si
/// se quedaran tras un corte, SQLite los aplicaría encima de la copia) y la pone en su sitio. Devuelve la copia de lo
/// anterior (o null si no había nada).
String? restoreBackup(String dataDir, String backupPath) {
  final src = File(backupPath);
  if (!src.existsSync()) throw ArgumentError('No existe $backupPath');
  try {
    final check = sqlite3.open(backupPath, mode: OpenMode.readOnly);
    try {
      final tables = check.select("SELECT name FROM sqlite_master WHERE type = 'table'").map((r) => r['name']).toSet();
      if (!tables.containsAll({'users', 'devices', 'rows', 'meta'})) throw const FormatException('No es una copia del servidor de TupuCash');
      final ok = check.select('PRAGMA integrity_check').first.values.first;
      if (ok != 'ok') throw FormatException('La copia está dañada: $ok');
    } finally {
      check.close();
    }
  } on SqliteException {
    throw const FormatException('No es una copia del servidor de TupuCash (no se ha tocado nada)');
  }
  final db = '$dataDir/tupucash.sqlite';
  String? before;
  if (File(db).existsSync()) {
    // Abrirla aplica lo pendiente del -wal, así lo guardado como «antes» está completo.
    final current = Store.open(db);
    try {
      final n = DateTime.now();
      String two(int x) => x.toString().padLeft(2, '0');
      before = '$dataDir/backups/antes-de-recuperar-${n.year}${two(n.month)}${two(n.day)}-${two(n.hour)}${two(n.minute)}${two(n.second)}.sqlite';
      Directory('$dataDir/backups').createSync(recursive: true);
      current.backupTo(before);
    } finally {
      current.close();
    }
  }
  for (final suffix in ['-wal', '-shm']) {
    final f = File('$db$suffix');
    if (f.existsSync()) f.deleteSync();
  }
  src.copySync('$db.tmp');
  File('$db.tmp').renameSync(db);
  // Época nueva: los dispositivos verán que el servidor volvió atrás y le subirán lo que tengan más reciente.
  final restored = Store.open(db);
  try {
    restored.db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('epoch', ?)", [newId()]);
  } finally {
    restored.close();
  }
  return before;
}
