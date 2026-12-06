import 'dart:io';

import '../core/ids.dart';
import 'backup.dart';
import 'repository.dart';

/// Copias automáticas: una interna (en la carpeta de la app, se guardan las 10 últimas) cada [internalHours] horas y
/// otra externa (un fichero elegido por el usuario en Drive, Descargas…, que se sobrescribe) cada [externalDays] días.
/// Se hacen al abrir o volver a la app cuando toca.
class AutoBackup {
  final Repository repo;
  final Directory dir; // carpeta de las copias internas
  final Future<void> Function(String uri, String path)? writeExternal;
  AutoBackup(this.repo, this.dir, {this.writeExternal});

  static const keep = 10;

  Future<({int internalHours, int externalDays, String? externalUri, int? lastInternal, int? lastExternal})> settings() async {
    final p = await repo.readPrefs();
    return (
      internalHours: int.tryParse(p['autoBackupHours'] ?? '') ?? 12,
      externalDays: int.tryParse(p['extBackupDays'] ?? '') ?? 7,
      externalUri: p['extBackupUri'],
      lastInternal: int.tryParse(p['lastAutoBackup'] ?? ''),
      lastExternal: int.tryParse(p['lastExtBackup'] ?? ''),
    );
  }

  /// Copias internas, de la más reciente a la más antigua.
  Future<List<File>> internalCopies() async {
    if (!await dir.exists()) return const [];
    final files = (await dir.list().toList()).whereType<File>().where((f) => f.path.endsWith('.${Backup.extension}')).toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  /// Una copia cada vez: al volver del selector de destino, la de «volver a la app» y la del botón coincidían y se
  /// pisaban el fichero temporal (la externa quedaba vacía).
  static Future<void> _queue = Future.value();

  /// Hace las copias que tocan. Devuelve (interna hecha, externa hecha).
  Future<(bool, bool)> runIfDue({DateTime? now, bool force = false}) {
    final run = _queue.then((_) => _run(now: now, force: force));
    _queue = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  Future<(bool, bool)> _run({DateTime? now, bool force = false}) async {
    final t = now ?? DateTime.now();
    final st = await settings();
    var didInternal = false, didExternal = false;
    File? made;
    Future<File> make() async {
      if (made != null) return made!;
      await dir.create(recursive: true);
      final name = 'TupuCash-${dateKey(t)}-${t.hour.toString().padLeft(2, '0')}${t.minute.toString().padLeft(2, '0')}.${Backup.extension}';
      // Se escribe en una subcarpeta propia de esta copia y luego se mueve: nunca a medias ni compartida.
      final work = await Directory('${dir.path}/.tmp-${DateTime.now().microsecondsSinceEpoch}').create(recursive: true);
      final tmp = await Backup(repo.db).exportTo(work, now: t);
      final dest = File('${dir.path}/$name');
      if (await dest.exists()) await dest.delete();
      final f = await tmp.rename(dest.path);
      await work.delete(recursive: true);
      return made = f;
    }

    if (st.internalHours > 0 && (force || st.lastInternal == null || t.millisecondsSinceEpoch - st.lastInternal! >= Duration(hours: st.internalHours).inMilliseconds)) {
      await make();
      await repo.setPref('lastAutoBackup', '${t.millisecondsSinceEpoch}');
      final all = await internalCopies();
      for (final old in all.skip(keep)) {
        await old.delete();
      }
      didInternal = true;
    }
    if (st.externalDays > 0 && st.externalUri != null && writeExternal != null &&
        (force || st.lastExternal == null || t.millisecondsSinceEpoch - st.lastExternal! >= Duration(days: st.externalDays).inMilliseconds)) {
      try {
        final f = await make();
        await writeExternal!(st.externalUri!, f.path);
        await repo.setPref('lastExtBackup', '${t.millisecondsSinceEpoch}');
        didExternal = true;
      } catch (_) {
        // Sin acceso al destino (se movió o se quitó el permiso): se reintentará la próxima vez.
      }
      if (!didInternal && made != null) await made!.delete(); // solo era para la externa
    }
    return (didInternal, didExternal);
  }
}
