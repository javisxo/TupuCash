import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/exporters.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/data/txn_extras.dart';
import 'package:tupucash/import/bank_formats.dart';

void main() {
  late AppDatabase db;
  late Repository repo;
  late String jar;
  late List<TxnView> views;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = Repository(db);
    jar = await repo.ensureDefaultJar('es');
    final bank = await (db.select(db.accounts)..where((a) => a.name.equals('Banco'))).getSingle();
    final cash = await (db.select(db.accounts)..where((a) => a.name.equals('Efectivo'))).getSingle();
    final sup = await (db.select(db.categories)..where((c) => c.name.equals('Supermercado'))).getSingle();
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR', split: [(sup.id, 4530)], date: '2026-12-03', note: 'Mercadona');
    await repo.addTransfer(jarId: jar, fromAccountId: bank.id, toAccountId: cash.id, amountMinor: 5000, currency: 'EUR', date: '2026-12-04');
    views = await repo.txnsBetween(jar, '2026-12-01', '2026-12-31');
  });
  tearDown(() => db.close());

  test('QIF: se puede volver a leer (ida y vuelta)', () {
    final q = toQif(views);
    expect(q, startsWith('!Type:Bank'));
    final back = qifRows(q)!.rows;
    expect(back.length, 2);
    final sup = back.firstWhere((r) => r.amount! < 0);
    expect((sup.date, sup.amount, sup.category, sup.subcategory), (DateTime(2026, 12, 3), -45.3, 'Comida', 'Supermercado'));
    expect(back.any((r) => r.category == "From 'Efectivo'" || r.category == "To 'Efectivo'"), isTrue);
  });

  test('PDF: un documento válido', () async {
    final bytes = await toPdf(
      title: 'Transacciones',
      subtitle: 'dic 2026',
      views: views,
      concept: (v) => v.txn.note,
      money: (m, c) => '${(m / 100).toStringAsFixed(2)} EUR',
      headers: const ['Fecha', 'Concepto', 'Cuenta', 'Importe'],
      totalLabel: 'Total',
    );
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(1000));
  });

  test('exportación completa: zip con todas las tablas en JSON y las fotos', () async {
    final dir = await Directory.systemTemp.createTemp('exp');
    final img = File('${dir.path}/t.jpg')..writeAsBytesSync([9, 9, 9]);
    await repo.addAttachment(jar, views.first.txn.id, img, dir);
    await repo.setPref('theme', 'light');
    await repo.setPref('lockPin', 'secreto');
    final zip = await exportAll(db, dir, attachmentsBase: dir, now: DateTime(2026, 12, 6));
    expect(zip.path.endsWith('TupuCash-export-2026-12-06.zip'), isTrue);
    final archive = ZipDecoder().decodeBytes(zip.readAsBytesSync());
    final data = jsonDecode(utf8.decode(archive.findFile('data.json')!.content)) as Map<String, dynamic>;
    expect(data['format'], 'tupucash-export');
    final tables = data['tables'] as Map<String, dynamic>;
    expect((tables['transactions'] as List).length, greaterThanOrEqualTo(2));
    expect(tables.containsKey('prefs'), isFalse, reason: 'los ajustes van aparte');
    final settings = jsonDecode(utf8.decode(archive.findFile('settings.json')!.content)) as Map<String, dynamic>;
    expect(settings['theme'], 'light');
    expect(settings.containsKey('lockPin'), isFalse, reason: 'el PIN no se exporta');
    expect(archive.files.where((f) => f.name.startsWith('attachments/')).length, 1);
    await dir.delete(recursive: true);
  });
}
