import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/core/ids.dart';
import 'package:tupucash/data/backup.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/recurring.dart';
import 'package:tupucash/data/reminders.dart';
import 'package:tupucash/data/reports.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/data/txn_extras.dart';

/// Banco de pruebas de rendimiento: una hucha con años de datos sintéticos y lo que la app consulta a menudo.
/// flutter test tool/bench_test.dart   (BENCH_TXNS=… para cambiar el tamaño)
void main() {
  test('rendimiento con muchos movimientos', () async {
    final n = int.tryParse(Platform.environment['BENCH_TXNS'] ?? '') ?? 30000;
    final dir = await Directory.systemTemp.createTemp('bench');
    final db = AppDatabase(NativeDatabase(File('${dir.path}/b.sqlite')));
    final repo = Repository(db);
    final jar = await repo.ensureDefaultJar('es');
    final rnd = Random(7);
    final accounts = <String>[];
    for (var i = 0; i < 20; i++) {
      accounts.add(await repo.createAccount(jarId: jar, name: 'Cuenta $i', group: i < 15 ? 'available' : 'investment', currency: 'EUR', openingMinor: 100000, locale: 'es'));
    }
    final cats = await (db.select(db.categories)..where((c) => c.jarId.equals(jar) & c.systemKey.isNull())).get();
    final expense = cats.where((c) => c.kind == 'expense').toList(), income = cats.where((c) => c.kind == 'income').toList();
    final start = DateTime(2019, 1, 1);
    final sw = Stopwatch()..start();
    await db.transaction(() async {
      for (var i = 0; i < n; i++) {
        final d = dateKey(start.add(Duration(days: (i * 2920 / n).floor())));
        final acc = accounts[rnd.nextInt(accounts.length)];
        if (i % 10 == 0) {
          await repo.addTransfer(jarId: jar, fromAccountId: acc, toAccountId: accounts[rnd.nextInt(accounts.length)], amountMinor: 1000 + rnd.nextInt(50000), currency: 'EUR', toCurrency: 'EUR', date: d, note: 't$i');
        } else {
          final inc = i % 7 == 0;
          final c = (inc ? income : expense)[rnd.nextInt((inc ? income : expense).length)];
          await repo.addIncomeExpense(jarId: jar, kind: inc ? 'income' : 'expense', accountId: acc, currency: 'EUR', split: [(c.id, 100 + rnd.nextInt(20000))], date: d, note: 'nota $i');
        }
      }
    });
    for (var i = 0; i < 30; i++) {
      await repo.createSchedule(jarId: jar, kind: 'expense', accountId: accounts[i % 15], categoryId: expense[i % expense.length].id, amountMinor: 999, startDate: '2026-0${1 + i % 9}-15', autoPost: i.isEven);
    }
    // ignore: avoid_print
    print('datos: ${sw.elapsedMilliseconds} ms para $n movimientos');

    final results = <String, int>{};
    Future<void> time(String name, Future<Object?> Function() f, {int runs = 3}) async {
      await f(); // en frío
      final sw = Stopwatch()..start();
      for (var i = 0; i < runs; i++) {
        await f();
      }
      results[name] = sw.elapsedMilliseconds ~/ runs;
    }

    final reports = ReportsRepo(repo);
    final accs = await (db.select(db.accounts)..where((a) => a.jarId.equals(jar))).get();
    final month = Period(DateTime(2026, 11, 1), DateTime(2026, 11, 30));
    final year = Period(DateTime(2026, 1, 1), DateTime(2026, 12, 31));
    final all = Period(DateTime(2019, 1, 1), DateTime(2026, 12, 31));
    await time('saldos de cuentas (Saldo)', () => repo.watchAccounts(jar).first);
    await time('movimientos de un mes (Hoy/calendario)', () => repo.watchTxns(jar, '2026-11-01', '2026-11-30').first);
    await time('totales de un mes', () => repo.watchTotals(jar, '2026-11-01', '2026-11-30').first);
    await time('pendientes (Hoy)', () => repo.watchPending(jar).first);
    await time('movimientos de una cuenta (300)', () => repo.watchAccountTxns(accounts.first).first);
    await time('uso de categorías', () => repo.watchCategoryUsage(jar).first);
    await time('categorías recientes (apuntar)', () => repo.recentCategoryIds(jar, 'expense'));
    await time('buscar «nota 12»', () => repo.searchTxns(jar, 'nota 12'));
    await time('informe gastos por categoría (año)', () => reports.breakdown(jar, year, 'expense'));
    await time('movimientos de 8 años (txnsBetween)', () => repo.txnsBetween(jar, all.fromKey, all.toKey));
    await time('informe mensual (8 años)', () => reports.monthly(jar, all));
    await time('flujo de caja (año)', () => reports.cashFlow(jar, year, accs));
    await time('serie de saldos (8 años)', () => reports.balanceSeries(jar, all, accs));
    await time('serie de saldos (mes)', () => reports.balanceSeries(jar, month, accs));
    await time('programados (runAll)', () => Recurring(db).runAll());
    await time('avisos (planReminders)', () => planReminders(repo, parseRemindRules(null)));
    await time('copia de seguridad', () => Backup(db).exportTo(dir), runs: 1);
    // ignore: avoid_print
    for (final e in results.entries) {
      // ignore: avoid_print
      print('${e.value.toString().padLeft(6)} ms  ${e.key}');
    }
    await db.close();
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 20)));
}
