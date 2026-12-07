import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/state/providers.dart';

/// Si otro dispositivo borra (o se queda sin) la hucha que este tiene abierta, al recibir el cambio la app pasa a otra
/// que exista y lo apunta, sin quedarse mostrando una hucha que ya no está.
void main() {
  test('la hucha abierta desaparece por la sincronización: pasa a otra y lo guarda', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    final personal = await repo.ensureDefaultJar('es');
    final negocio = await repo.createJar('Negocio', locale: 'es', color: 1);
    await repo.setPref('jar', negocio);
    final c = ProviderContainer(overrides: [
      repositoryProvider.overrideWithValue(repo),
      initialSettingsProvider.overrideWithValue(AppSettings(accent: 'blue', theme: 'dark', locale: 'es', jarId: negocio)),
    ]);
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    expect(c.read(settingsProvider).jarId, negocio);
    // Llega del servidor: «Negocio» borrada en el otro móvil (lo mismo que hace la sincronización al aplicarlo).
    await repo.deleteJar(negocio);
    await c.read(settingsProvider.notifier).reloadFromPrefs();
    expect(c.read(settingsProvider).jarId, personal);
    expect(c.read(settingsProvider).accent, 'green', reason: 'con el color de la hucha a la que pasa');
    expect((await repo.readPrefs())['jar'], personal, reason: 'y se apunta, para el próximo arranque');
  });
}
