import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/ui/lock.dart' show AppLock;

/// Bloqueo con PIN: límite de intentos y espera creciente.
void main() {
  late Repository repo;
  final t = DateTime(2026, 12, 7, 10);

  setUp(() async {
    repo = Repository(AppDatabase(NativeDatabase.memory()));
    await AppLock.setPin(repo, '2580');
  });
  tearDown(() => repo.db.close());

  Future<void> fail(int times, {DateTime? at}) async {
    for (var i = 0; i < times; i++) {
      expect(await AppLock.attempt(repo, '1111', now: at ?? t), isFalse);
    }
  }

  test('espera tras cada fallo: nada los 5 primeros; después el doble cada vez, hasta 1 hora', () {
    for (var f = 0; f < AppLock.freeTries; f++) {
      expect(AppLock.waitAfter(f), Duration.zero);
    }
    expect(AppLock.waitAfter(5), const Duration(seconds: 30));
    expect(AppLock.waitAfter(6), const Duration(minutes: 1));
    expect(AppLock.waitAfter(7), const Duration(minutes: 2));
    expect(AppLock.waitAfter(11), const Duration(minutes: 32));
    expect(AppLock.waitAfter(12), AppLock.maxWait);
    expect(AppLock.waitAfter(1000), AppLock.maxWait);
  });

  test('4 fallos sin espera; el 5.º obliga a esperar y mientras tanto no vale ni el PIN bueno', () async {
    await fail(4);
    expect(await AppLock.blockedUntil(repo, now: t), isNull);
    await fail(1);
    expect(await AppLock.blockedUntil(repo, now: t), t.add(const Duration(seconds: 30)));

    final during = t.add(const Duration(seconds: 10));
    expect(await AppLock.attempt(repo, '2580', now: during), isFalse, reason: 'durante la espera no se comprueba');
    expect(await AppLock.blockedUntil(repo, now: during), t.add(const Duration(seconds: 30)), reason: 'ni alarga la espera');

    // Pasada la espera, el PIN bueno entra y se olvidan los fallos: se vuelve a tener 5 intentos libres.
    final after = t.add(const Duration(seconds: 31));
    expect(await AppLock.attempt(repo, '2580', now: after), isTrue);
    await fail(4, at: after);
    expect(await AppLock.blockedUntil(repo, now: after), isNull);
  });

  test('cada fallo tras la espera la dobla', () async {
    await fail(5);
    final t2 = t.add(const Duration(seconds: 30));
    await fail(1, at: t2);
    expect(await AppLock.blockedUntil(repo, now: t2), t2.add(const Duration(minutes: 1)));
  });

  test('si el reloj del móvil se atrasa, la espera no pasa nunca de 1 hora', () async {
    await fail(5);
    final back = t.subtract(const Duration(days: 2));
    expect(await AppLock.blockedUntil(repo, now: back), back.add(AppLock.maxWait));
    expect(await AppLock.blockedUntil(repo, now: back.add(AppLock.maxWait + const Duration(seconds: 1))), isNull);
  });

  test('elegir PIN guarda su longitud y olvida los fallos', () async {
    expect(await AppLock.pinLength(repo), 4);
    await fail(5);
    await AppLock.setPin(repo, '123456');
    expect(await AppLock.pinLength(repo), 6);
    expect(await AppLock.blockedUntil(repo, now: t), isNull);
    expect(await AppLock.attempt(repo, '123456', now: t), isTrue);
  });

  test('PIN de una versión anterior (sin longitud guardada): al acertar se guarda', () async {
    await repo.setPref('lockLen', '');
    expect(await AppLock.pinLength(repo), isNull);
    expect(await AppLock.attempt(repo, '2580', now: t), isTrue);
    expect(await AppLock.pinLength(repo), 4);
  });

  test('desbloquear con huella también olvida los fallos', () async {
    await fail(5);
    await AppLock.unlocked(repo);
    expect(await AppLock.blockedUntil(repo, now: t), isNull);
  });
}
