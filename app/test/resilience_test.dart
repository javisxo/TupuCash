import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'dart:io';

import 'package:tupucash/core/calc.dart';
import 'package:tupucash/core/ids.dart';
import 'package:tupucash/core/money.dart';
import 'package:tupucash/data/backup.dart';
import 'package:tupucash/import/bank_formats.dart';
import 'package:tupucash/import/csv.dart';
import 'package:tupucash/import/csv_import.dart';
import 'package:tupucash/import/monefy_backup.dart';
import 'package:tupucash/import/money_pro.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/recurring.dart';
import 'package:tupucash/data/reports.dart';
import 'package:tupucash/data/repository.dart';

/// Casos límite que no deben romper la app.
void main() {
  test('informes de muchos años: más de 32 766 movimientos no rompen la consulta de sus líneas', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    final jar = await repo.ensureDefaultJar('es');
    final txns = [
      for (var i = 0; i < 40000; i++)
        Txn(id: 't$i', createdAt: 0, createdBy: '', updatedAt: 0, updatedBy: '', clock: '', jarId: jar, date: '2026-01-01', kind: 'expense', status: 'paid', note: '', reference: '', pendingConfirmation: false),
    ];
    final views = await repo.viewsOf(txns);
    expect(views.length, 40000);
    await db.close();
  });

  test('los informes sumados en SQLite dan lo mismo que sumando movimiento a movimiento', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    final rr = ReportsRepo(repo);
    final jar = await repo.ensureDefaultJar('es');
    final rnd = Random(3);
    final accs = (await (db.select(db.accounts)..where((a) => a.jarId.equals(jar))).get()).map((a) => a.id).toList();
    accs.add(await repo.createAccount(jarId: jar, name: 'Fondo', group: 'investment', currency: 'EUR', locale: 'es'));
    final cats = await (db.select(db.categories)..where((c) => c.jarId.equals(jar) & c.systemKey.isNull())).get();
    final exp = cats.where((c) => c.kind == 'expense').toList(), inc = cats.where((c) => c.kind == 'income').toList();
    final sched = await repo.createSchedule(jarId: jar, kind: 'expense', accountId: accs[0], categoryId: exp[0].id, amountMinor: 999, startDate: '2026-01-05');
    for (var i = 0; i < 600; i++) {
      final d = dateKey(DateTime(2026, 1, 1).add(Duration(days: rnd.nextInt(330))));
      final a = accs[rnd.nextInt(accs.length)];
      final r = rnd.nextInt(10);
      String id;
      if (r < 2) {
        id = await repo.addTransfer(jarId: jar, fromAccountId: a, toAccountId: accs[rnd.nextInt(accs.length)], amountMinor: 100 + rnd.nextInt(9000), currency: 'EUR', date: d);
      } else if (r < 4) {
        id = await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: a, currency: 'EUR',
            split: [(exp[rnd.nextInt(exp.length)].id, 100 + rnd.nextInt(5000)), (exp[rnd.nextInt(exp.length)].id, 100 + rnd.nextInt(5000))], date: d);
      } else {
        final income = r == 9;
        id = await repo.addIncomeExpense(jarId: jar, kind: income ? 'income' : 'expense', accountId: a, currency: 'EUR',
            split: [((income ? inc : exp)[rnd.nextInt((income ? inc : exp).length)].id, 100 + rnd.nextInt(20000))], date: d,
            status: rnd.nextInt(8) == 0 ? 'planned' : 'paid');
      }
      if (rnd.nextInt(15) == 0) await repo.deleteTxn(id);
      if (rnd.nextInt(12) == 0) await db.customStatement('UPDATE transactions SET schedule_id = ? WHERE id = ?', [sched, id]);
    }
    final catById = {for (final c in await db.select(db.categories).get()) c.id: c};
    for (final p in [Period(DateTime(2026, 1, 1), DateTime(2026, 12, 31)), Period.month(DateTime(2026, 5))]) {
      for (final filter in [null, {accs[1]}]) {
        // Lo esperado, como se calculaba antes: con cada movimiento cargado.
        final views = await rr.txns(jar, p, accountIds: filter);
        final income = <String, int>{}, expense = <String, int>{}, fixed = <String, int>{}, byCat = <String, int>{};
        for (final v in views) {
          final k = v.txn.date.substring(0, 7);
          for (final l in v.lines) {
            final c = l.categoryId == null ? null : catById[l.categoryId];
            if (c == null) continue;
            if (c.kind == 'expense') {
              expense[k] = (expense[k] ?? 0) + l.baseMinor;
              if (v.txn.scheduleId != null) fixed[k] = (fixed[k] ?? 0) + l.baseMinor;
              byCat[c.id] = (byCat[c.id] ?? 0) + l.baseMinor;
            } else if (c.kind == 'income') {
              income[k] = (income[k] ?? 0) - l.baseMinor;
            }
          }
        }
        final m = await rr.monthly(jar, p, accountIds: filter);
        for (final f in m) {
          final k = '${f.month.year}-${f.month.month.toString().padLeft(2, '0')}';
          expect((f.income, f.expense, f.fixedExpense), (income[k] ?? 0, expense[k] ?? 0, fixed[k] ?? 0), reason: '$k $filter');
        }
        final b = await rr.breakdown(jar, p, 'expense', accountIds: filter);
        final total = byCat.values.fold(0, (a, x) => a + x);
        expect(b.fold(0, (a, x) => a + x.amount), total, reason: 'desglose $filter');
      }
      // Flujo de caja de dos cuentas, frente al cálculo antiguo.
      final ids = {accs[0], accs[1]};
      final cf = await rr.cashFlow(jar, p, [for (final a in await db.select(db.accounts).get()) if (ids.contains(a.id)) a]);
      final inflow = <String, int>{}, outflow = <String, int>{};
      for (final v in await rr.txns(jar, p)) {
        final mine = v.lines.where((l) => l.accountId != null && ids.contains(l.accountId));
        if (mine.isEmpty) continue;
        if (v.txn.kind == 'transfer' && !v.lines.any((l) => l.accountId != null && !ids.contains(l.accountId))) continue;
        final k = v.txn.date.substring(0, 7);
        for (final l in mine) {
          if (l.baseMinor > 0) inflow[k] = (inflow[k] ?? 0) + l.baseMinor;
          if (l.baseMinor < 0) outflow[k] = (outflow[k] ?? 0) - l.baseMinor;
        }
      }
      for (final (m, i, o) in cf) {
        final k = '${m.year}-${m.month.toString().padLeft(2, '0')}';
        expect((i, o), (inflow[k] ?? 0, outflow[k] ?? 0), reason: 'flujo $k');
      }
    }
    await db.close();
  });

  test('teclado del importe: miles de pulsaciones al azar nunca dan error ni importes raros', () {
    final rnd = Random(11);
    const keys = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9', ',', '+', '−', '×', '÷', '⌫'];
    for (final decimals in [2, 8]) {
      for (var run = 0; run < 3000; run++) {
        var e = AmountExpression('0', decimals);
        for (var i = 0; i < rnd.nextInt(30); i++) {
          e = e.press(keys[rnd.nextInt(keys.length)]);
          expect(e.value.isFinite, isTrue, reason: e.text);
          expect(e.cents, greaterThanOrEqualTo(-1 << 50), reason: e.text);
          expect(e.text, isNotEmpty);
        }
      }
    }
    // Dividir entre cero o resultados negativos: el importe no es negativo ni infinito.
    var e = const AmountExpression();
    for (final k in ['5', '÷', '0']) {
      e = e.press(k);
    }
    expect(e.value.isFinite, isTrue);
  });

  test('importes con formatos raros: se leen o se descartan, sin errores', () {
    final rnd = Random(5);
    const chars = r"0123456789.,-+ €$()abcE'";
    for (var i = 0; i < 5000; i++) {
      final s = List.generate(rnd.nextInt(14), (_) => chars[rnd.nextInt(chars.length)]).join();
      final v = parseAmount(s);
      if (v != null) expect(v.isFinite, isTrue, reason: s);
      for (final f in ['dd/MM/yyyy', 'yyyy-MM-dd', 'MM/dd/yyyy']) {
        parseDate(s, f);
      }
    }
    expect(Money.format(1 << 53, 'EUR', locale: 'es'), isNotEmpty);
    expect(Money.format(-(1 << 53), 'USD', locale: 'en'), isNotEmpty);
    expect(Money.format(123456, 'XYZ', locale: 'es'), isNotEmpty, reason: 'moneda desconocida');
  });

  test('ficheros basura en los importadores: los rechazan sin romperse', () async {
    final rnd = Random(9);
    final dir = await Directory.systemTemp.createTemp('fuzz');
    final samples = <String>[
      '',
      '﻿',
      ',,,,\n,,,',
      '"sin cerrar,1,2\n3,4',
      '<OFX><STMTTRN><TRNAMT>abc</TRNAMT></STMTTRN>',
      '!Type:Bank\nD99/99/9999\nTx\n^',
      'OFXHEADER:100\n<OFX><BANKTRANLIST><STMTTRN><DTPOSTED>2026<TRNAMT>-1,5</STMTTRN>',
      List.generate(2000, (_) => String.fromCharCode(rnd.nextInt(0xD7FF))).join(),
    ];
    for (final text in samples) {
      final t = parseCsv(text);
      guessMapping(t);
      applyMapping(t, guessMapping(t));
      ofxRows(text);
      qifRows(text);
      fireflyRows(text);
      bluecoinsRows(text);
    }
    for (var i = 0; i < 20; i++) {
      final bytes = Uint8List.fromList(List.generate(rnd.nextInt(4096), (_) => rnd.nextInt(256)));
      expect(await MonefyBackup.read(bytes, tempDir: dir), isNull);
      await expectLater(MoneyProBackup.parse(bytes, tempDir: dir), throwsA(isA<FormatException>()));
      final f = File('${dir.path}/x$i.tupucash')..writeAsBytesSync(bytes);
      expect(() => Backup.inspect(f.path, currentSchema: 11), throwsA(isA<BackupException>()));
    }
    await dir.delete(recursive: true);
  });

  test('programados en fechas límite: día 31, 29 de febrero, intervalos raros y diarios muy antiguos', () {
    expect(occurrences(start: '2026-01-31', freq: 'month', interval: 1, until: '2026-05-31'),
        ['2026-01-31', '2026-02-28', '2026-03-31', '2026-04-30', '2026-05-31']);
    expect(occurrences(start: '2024-02-29', freq: 'year', interval: 1, until: '2028-12-31'),
        ['2024-02-29', '2025-02-28', '2026-02-28', '2027-02-28', '2028-02-29']);
    expect(occurrences(start: '2026-03-01', freq: 'month', interval: 0, until: '2026-05-01'), ['2026-03-01', '2026-04-01', '2026-05-01'],
        reason: 'intervalo 0: como 1, sin repetir la misma fecha');
    // Diario empezado hace 20 años: sigue generando lo de ahora (antes se paraba a las 5000 vueltas).
    final d = occurrences(start: '2006-01-01', freq: 'day', interval: 1, afterExclusive: '2026-12-01', until: '2026-12-05');
    expect(d, ['2026-12-02', '2026-12-03', '2026-12-04', '2026-12-05']);
    final w = occurrences(start: '1990-01-01', freq: 'week', interval: 2, afterExclusive: '2026-11-01', until: '2026-12-01');
    expect(w, isNotEmpty);
    expect(w.every((k) => k.compareTo('2026-11-01') > 0), isTrue);
    // Cambio de hora (último domingo de marzo/octubre): una fecha por día, sin saltos ni repeticiones.
    final dst = occurrences(start: '2026-03-27', freq: 'day', interval: 1, until: '2026-04-01');
    expect(dst, ['2026-03-27', '2026-03-28', '2026-03-29', '2026-03-30', '2026-03-31', '2026-04-01']);
    expect(occurrences(start: '2026-10-24', freq: 'day', interval: 1, until: '2026-10-27').length, 4);
  });
}
