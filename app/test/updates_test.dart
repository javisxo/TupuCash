import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/data/updates.dart';

Map<String, dynamic> release(String tag) => {
      'tag_name': tag,
      'body': '## Novedades\n- Algo',
      'html_url': 'https://github.com/$updateRepo/releases/tag/$tag',
      'draft': false,
      'prerelease': false,
      'assets': [
        {'name': 'TupuCash-${tag.substring(1)}-arm64.apk', 'browser_download_url': 'https://x/a.apk', 'size': 10},
        {'name': 'TupuCash-${tag.substring(1)}-universal.apk', 'browser_download_url': 'https://x/u.apk', 'size': 30},
      ],
    };

void main() {
  test('la versión de la app coincide con la de pubspec.yaml', () {
    final v = RegExp(r'^version:\s*([0-9.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
    expect(appVersion, v);
  });

  test('comparar versiones', () {
    expect(compareVersions('0.8.10', '0.8.9'), greaterThan(0));
    expect(compareVersions('0.9.0', '0.8.99'), greaterThan(0));
    expect(compareVersions('1.0.0', '1.0.0+5'), 0);
    expect(compareVersions('0.8.7', '0.8.8'), lessThan(0));
    expect(compareVersions('v0.8', '0.8.0'), 0);
  });

  test('elige la APK del procesador del móvil', () {
    final r = AppRelease.fromGitHub(release('v0.8.8'))!;
    expect(r.version, '0.8.8');
    expect(r.apkFor(['arm64-v8a', 'armeabi-v7a'])!.name, contains('arm64'));
    expect(r.apkFor(['x86_64'])!.name, contains('universal'));
    expect(AppRelease.fromGitHub({...release('v0.9.0'), 'prerelease': true}), isNull, reason: 'las de prueba no se ofrecen');
  });

  test('frecuencia, «Ahora no» y «Buscar ahora»', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    var calls = 0;
    var latest = release('v0.8.8');
    final u = Updates(repo, current: '0.8.7', fetchLatest: () async {
      calls++;
      return latest;
    });
    final t0 = DateTime(2026, 12, 6, 10);
    var r = await u.check(now: t0);
    expect(r.release?.version, '0.8.8');
    expect(calls, 1);
    // Por defecto, una vez al día: dentro de un rato no se vuelve a consultar, pero se sigue ofreciendo.
    r = await u.check(now: t0.add(const Duration(hours: 2)));
    expect(calls, 1);
    expect(r.release?.version, '0.8.8');
    // «Ahora no»: deja de ofrecerse esa versión… salvo con «Buscar ahora».
    await u.skip('0.8.8');
    expect((await u.check(now: t0.add(const Duration(hours: 3)))).release, isNull);
    expect((await u.check(force: true, now: t0.add(const Duration(hours: 3)))).release?.version, '0.8.8');
    // Sale otra más nueva: sí se avisa.
    latest = release('v0.8.9');
    expect((await u.check(now: t0.add(const Duration(days: 1)))).release?.version, '0.8.9');
    // Nunca: no consulta sola.
    await repo.setPref('updateEvery', 'never');
    final before = calls;
    await u.check(now: t0.add(const Duration(days: 10)));
    expect(calls, before);
    // Ya actualizado: nada que ofrecer.
    final same = Updates(repo, current: '0.8.9', fetchLatest: () async => latest);
    expect((await same.check(force: true)).release, isNull);
    // Sin red: no rompe.
    final offline = Updates(repo, current: '0.8.7', fetchLatest: () async => null);
    expect((await offline.check(force: true)).checked, isFalse);
    await db.close();
  });
}
