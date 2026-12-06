import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/auto_backup.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';

void main() {
  test('copia interna cada 12 h (se guardan 10) y externa cada 7 días en el destino elegido', () async {
    final dir = await Directory.systemTemp.createTemp('auto');
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    await repo.ensureDefaultJar('es');
    final written = <String>[];
    final ab = AutoBackup(repo, Directory('${dir.path}/backups'), writeExternal: (uri, path) async => written.add(uri));
    var t = DateTime(2026, 12, 6, 10);
    expect(await ab.runIfDue(now: t), (true, false), reason: 'sin destino externo todavía');
    expect(await ab.runIfDue(now: t.add(const Duration(hours: 3))), (false, false), reason: 'no han pasado 12 h');
    await repo.setPref('extBackupUri', 'content://drive/doc/1');
    expect(await ab.runIfDue(now: t.add(const Duration(hours: 4))), (false, true), reason: 'la externa no se había hecho nunca');
    expect(written, ['content://drive/doc/1']);
    for (var i = 1; i <= 14; i++) {
      t = t.add(const Duration(hours: 13));
      await ab.runIfDue(now: t);
    }
    expect((await ab.internalCopies()).length, AutoBackup.keep, reason: 'solo las 10 últimas');
    expect(written.length, 1 + 1, reason: 'una más pasados 7 días');
    await repo.setPref('autoBackupHours', '0');
    await repo.setPref('extBackupDays', '0');
    expect(await ab.runIfDue(now: t.add(const Duration(days: 30))), (false, false), reason: 'desactivadas');
    await db.close();
    await dir.delete(recursive: true);
  });

  test('dos copias a la vez no se pisan (la externa nunca sale vacía)', () async {
    final dir = await Directory.systemTemp.createTemp('auto2');
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    await repo.ensureDefaultJar('es');
    await repo.setPref('extBackupUri', 'content://x');
    final sizes = <int>[];
    final ab = AutoBackup(repo, Directory('${dir.path}/b'), writeExternal: (uri, path) async => sizes.add(await File(path).length()));
    await Future.wait([ab.runIfDue(force: true), ab.runIfDue(force: true), ab.runIfDue(force: true)]);
    expect(sizes.length, 3);
    expect(sizes.every((x) => x > 0), isTrue);
    expect((await ab.internalCopies()).every((f) => f.lengthSync() > 0), isTrue);
    await db.close();
    await dir.delete(recursive: true);
  });
}
