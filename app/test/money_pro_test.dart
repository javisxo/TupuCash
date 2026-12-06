import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/import/money_pro.dart';
import 'package:tupucash/import/money_pro_import.dart';

/// Genera una copia `.back` sintética con el formato de Money Pro (DATA_MODEL.md §8).
Future<Uint8List> fakeBackup(Directory dir, {double cajaStored = 1985.25}) async {
  final path = '${dir.path}/fake.sqlite';
  final db = sql.sqlite3.open(path);
  db.execute('''
    CREATE TABLE currency (key TEXT PRIMARY KEY, rate REAL, isDefault INTEGER, decimalPlaces INTEGER);
    CREATE TABLE balance (primaryKey TEXT PRIMARY KEY, sum REAL, isDeleted INTEGER, currencyKey TEXT, indexNumber INTEGER,
      balanceType INTEGER, name TEXT, isHidden INTEGER);
    CREATE TABLE category (primaryKey TEXT PRIMARY KEY, name TEXT, flowType INTEGER, parentPrimaryKey TEXT, hidden INTEGER,
      isDeleted INTEGER, indexNumber INTEGER);
    CREATE TABLE splitTransaction (primaryKey TEXT, transactionsPrimaryKey TEXT, categoryPrimaryKey TEXT, sum REAL, "index" INT);
    CREATE TABLE transactions (primaryKey TEXT PRIMARY KEY, sum REAL, description TEXT, date DOUBLE, transactionType INTEGER,
      cashFlowPrimaryKey TEXT, secondCashFlowPrimaryKey TEXT, assetsPrimaryKey TEXT, secondSum REAL, isDeleted INTEGER,
      isCleared INTEGER, checkNumber TEXT, transactionClassType INTEGER DEFAULT 0);
  ''');
  db.execute("INSERT INTO currency VALUES ('EUR',1,1,2),('USD',1.25,0,2)");
  db.execute('''INSERT INTO balance VALUES
    ('caja',$cajaStored,0,'EUR',0,0,'Caja',0),
    ('usd',125,0,'USD',1,0,'Wallet USD',0),
    ('fondo',300,0,'EUR',2,2,'Fondo',0),
    ('vieja',0,1,'EUR',3,0,'Borrada',0)''');
  db.execute('''INSERT INTO category VALUES
    ('food','Comida',2,'',0,0,0),('super','Supermercado',2,'food',0,0,0),('rest','Restaurantes',2,'food',0,0,1),
    ('car','Vehículo',2,'',0,0,1),('fuel','Combustible',2,'car',0,0,0),
    ('nouse','Sin uso',2,'',0,0,2),
    ('sal','Salario',1,'',0,0,0),('del','Borrada',2,'',0,1,3)''');
  // Cuenta por defecto de algunas categorías (columna de Money Pro).
  db.execute('ALTER TABLE category ADD COLUMN defaultCashFlowPrimaryKey TEXT');
  db.execute("UPDATE category SET defaultCashFlowPrimaryKey = 'caja' WHERE primaryKey = 'car'");
  db.execute("UPDATE category SET defaultCashFlowPrimaryKey = 'usd' WHERE primaryKey = 'fuel'");
  final d = DateTime(2026, 11, 15).millisecondsSinceEpoch / 1000;
  // [pk, type, sum, from, to, asset, secondSum, desc]
  final rows = [
    ['t1', 7, 1000.0, 'caja', '', '', 0.0, ''], // saldo inicial
    ['t2', 1, 1500.0, 'caja', '', '', 0.0, 'Nómina'],
    ['t3', 0, 40.25, 'caja', '', '', 0.0, 'Compra'], // split 30 + 10.25
    ['t4', 0, 50.0, 'caja', '', '', 0.0, 'Gasolinera'],
    ['t5', 2, 100.0, 'caja', 'usd', '', 125.0, 'A dólares'], // EUR → USD
    ['t6', 3, 300.0, 'caja', '', 'fondo', 0.0, 'Aportación'],
    ['t7', 8, -24.5, 'caja', '', '', 0.0, ''], // ajuste
    ['t8', 4, 99.0, 'caja', '', '', 0.0, ''], // tipo no soportado
  ];
  for (final r in rows) {
    db.execute("INSERT INTO transactions VALUES (?,?,?,?,?,?,?,?,?,0,1,'',0)", [r[0], r[2], r[7], d, r[1], r[3], r[4], r[5], r[6]]);
  }
  db.execute("INSERT INTO transactions VALUES ('tdel',999,'',?,0,'caja','','',0,1,0,'',0)", [d]);
  // Plantilla de un programado (Money Pro no la cuenta en el saldo).
  db.execute("INSERT INTO transactions VALUES ('tplan',20,'Plan',?,0,'caja','','',0,0,1,'',1)", [d]);
  db.execute("INSERT INTO splitTransaction VALUES ('s9','tplan','food',20,0)");
  db.execute('''INSERT INTO splitTransaction VALUES
    ('s1','t2','sal',1500,0),('s2','t3','super',30,0),('s3','t3','rest',10.25,1),('s4','t4','fuel',50,0)''');
  db.close();

  final dbBytes = await File(path).readAsBytes();
  const plist = '<?xml version="1.0"?><plist><dict><key>accountName</key><string>Prueba</string></dict></plist>';
  final out = BytesBuilder();
  void entry(String name, List<int> data) {
    out.add(utf8.encode('$name\n${data.length}\n'));
    out.add(data);
    out.add([10]);
  }

  entry('info.plist', utf8.encode(plist));
  entry('/.0000/database.sql', dbBytes);
  entry('/.0000/ObjectsData/t3/images/ticket.jpg', [1, 2, 3]);
  return out.toBytes();
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('mp'));
  tearDown(() async => dir.delete(recursive: true));

  test('lee el contenedor y la base de datos', () async {
    final b = await MoneyProBackup.parse(await fakeBackup(dir), tempDir: dir);
    expect(b.profileName, 'Prueba');
    expect(b.baseCurrency, 'EUR');
    expect(b.accounts.map((a) => a.name), ['Caja', 'Wallet USD', 'Fondo'], reason: 'las borradas no entran');
    expect(b.accounts.firstWhere((a) => a.name == 'Fondo').group, 'investment', reason: 'activo con compras → inversión');
    expect(b.transactions.length, 8);
    expect(b.transactions.where((t) => t.isPlan).map((t) => t.id), ['tplan']);
    expect(b.unsupported, 1);
    expect(b.attachments, 1);
    expect(b.usedCategoryIds, containsAll(['food', 'super', 'rest', 'car', 'fuel', 'sal']));
    expect(b.usedCategoryIds, isNot(contains('nouse')));
  });

  test('un fichero cualquiera no se acepta', () async {
    expect(() => MoneyProBackup.parse(Uint8List.fromList(utf8.encode('hola mundo')), tempDir: dir), throwsFormatException);
  });

  test('importa a una hucha nueva con saldos correctos', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    await repo.ensureDefaultJar('es');
    final b = await MoneyProBackup.parse(await fakeBackup(dir), tempDir: dir);
    final r = await MoneyProImporter(repo).run(b, const ImportOptions(jarName: 'Prueba', locale: 'es'));

    expect(r.transactions, 7);
    expect(r.mismatches, isEmpty, reason: 'Caja: 1000 + 1500 − 40,25 − 50 − 100 − 300 − 24,50 = 1985,25');
    final acc = {for (final a in await repo.watchAccounts(r.jarId).first) a.account.name: a};
    expect(acc['Caja']!.balanceMinor, 100000 + 150000 - 4025 - 5000 - 10000 - 30000 - 2450);
    expect(acc['Wallet USD']!.balanceMinor, 12500);
    expect(acc['Wallet USD']!.account.currency, 'USD');
    expect(acc['Fondo']!.balanceMinor, 30000);

    // Toda transacción cuadra en la moneda de la hucha.
    final lines = await (db.select(db.txnLines)..where((l) => l.jarId.equals(r.jarId))).get();
    final sums = <String, int>{};
    for (final l in lines) {
      sums[l.transactionId] = (sums[l.transactionId] ?? 0) + l.baseMinor;
    }
    expect(sums.values.every((v) => v == 0), isTrue);

    // Categorías: sin la no usada; subcategorías con icono propio deducido del nombre.
    final cats = await (db.select(db.categories)..where((c) => c.jarId.equals(r.jarId) & c.systemKey.isNull())).get();
    expect(cats.map((c) => c.name), isNot(contains('Sin uso')));
    expect(cats.firstWhere((c) => c.name == 'Combustible').icon, 'fuel');
    expect(cats.firstWhere((c) => c.name == 'Supermercado').icon, 'cart');
    // Cuentas por defecto como en Money Pro.
    expect(cats.firstWhere((c) => c.name == 'Vehículo').defaultAccountId, acc['Caja']!.account.id);
    expect(cats.firstWhere((c) => c.name == 'Combustible').defaultAccountId, acc['Wallet USD']!.account.id);
    expect(cats.firstWhere((c) => c.name == 'Comida').defaultAccountId, isNull);

    // Gastos del mes: 40,25 + 50; la aportación al fondo no es gasto.
    final t = await repo.watchTotals(r.jarId, '2026-11-01', '2026-11-30').first;
    expect(t.expense, 9025);
    expect(t.income, 150000);

    // No toca la hucha que ya existía.
    expect((await db.select(db.jars).get()).length, 2);
    await db.close();
  });

  test('detecta saldos que no cuadran y el ajuste los iguala', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    final b = await MoneyProBackup.parse(await fakeBackup(dir, cajaStored: 2000), tempDir: dir);
    final r = await MoneyProImporter(repo).run(b, const ImportOptions(jarName: 'Prueba', locale: 'es'));
    expect(r.mismatches.map((m) => m.account), ['Caja']);
    final caja = (await repo.watchAccounts(r.jarId).first).firstWhere((a) => a.account.name == 'Caja');
    await repo.adjustBalance(jarId: r.jarId, accountId: caja.account.id, targetMinor: r.mismatches.first.expectedMinor,
        currentMinor: caja.balanceMinor, currency: 'EUR');
    final after = (await repo.watchAccounts(r.jarId).first).firstWhere((a) => a.account.name == 'Caja');
    expect(after.balanceMinor, 200000);
    await db.close();
  });

  test('cuadrar tras importar corrige el saldo inicial sin crear ajustes visibles', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    final b = await MoneyProBackup.parse(await fakeBackup(dir, cajaStored: 2000), tempDir: dir);
    final r = await MoneyProImporter(repo).run(b, const ImportOptions(jarName: 'Prueba', locale: 'es'));
    final caja = (await repo.watchAccounts(r.jarId).first).firstWhere((a) => a.account.name == 'Caja');
    final before = (await repo.watchTxns(r.jarId, '2000-01-01', '2100-01-01').first).length;
    await repo.adjustOpening(jarId: r.jarId, accountId: caja.account.id, diff: r.mismatches.first.expectedMinor - caja.balanceMinor, currency: 'EUR');
    final after = (await repo.watchAccounts(r.jarId).first).firstWhere((a) => a.account.name == 'Caja');
    expect(after.balanceMinor, 200000);
    final list = await repo.watchTxns(r.jarId, '2000-01-01', '2100-01-01').first;
    expect(list.length, before, reason: 'no aparece ningún movimiento nuevo');
    expect(list.any((v) => v.txn.kind == 'opening'), isFalse, reason: 'los saldos iniciales no se listan');
    await db.close();
  });

  test('opción de importar también las categorías sin uso', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    final b = await MoneyProBackup.parse(await fakeBackup(dir), tempDir: dir);
    final r = await MoneyProImporter(repo)
        .run(b, const ImportOptions(jarName: 'Prueba', locale: 'es', skipUnusedCategories: false));
    final names = (await (db.select(db.categories)..where((c) => c.jarId.equals(r.jarId))).get()).map((c) => c.name);
    expect(names, contains('Sin uso'));
    expect(names, isNot(contains('Borrada')));
    await db.close();
  });

  test('reparar una importación antigua: quita las plantillas y el ajuste que las compensaba', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    await repo.ensureDefaultJar('es');
    final b = await MoneyProBackup.parse(await fakeBackup(dir), tempDir: dir);
    final r = await MoneyProImporter(repo).run(b, const ImportOptions(jarName: 'Prueba', locale: 'es'));
    expect(r.mismatches, isEmpty, reason: 'la plantilla ya no se importa');
    final caja = await (db.select(db.accounts)..where((a) => a.jarId.equals(r.jarId) & a.name.equals('Caja'))).getSingle();
    Future<int> bal() async => (await repo.watchAccounts(r.jarId).first).firstWhere((x) => x.account.id == caja.id).balanceMinor;
    final good = await bal();
    // Como lo dejaba la 0.8.2: la plantilla importada como gasto y el ajuste del botón «Ajustar a los saldos».
    final cat = await (db.select(db.categories)..where((c) => c.jarId.equals(r.jarId) & c.name.equals('Comida'))).getSingle();
    final old = await repo.addIncomeExpense(jarId: r.jarId, kind: 'expense', accountId: caja.id, currency: 'EUR', split: [(cat.id, 2000)], date: '2025-05-01');
    await db.customStatement("UPDATE transactions SET import_source = 'moneypro', import_ref = 'tplan' WHERE id = ?", [old]);
    await repo.adjustBalance(jarId: r.jarId, accountId: caja.id, targetMinor: good, currentMinor: good - 2000, currency: 'EUR');
    // Y algo apuntado después, que no se debe tocar.
    await repo.addIncomeExpense(jarId: r.jarId, kind: 'expense', accountId: caja.id, currency: 'EUR', split: [(cat.id, 500)], date: '2026-12-05');
    expect(await bal(), good - 500);

    final plan = await MoneyProRepairer(repo).plan(r.jarId, b);
    expect(plan.txnIds, [old]);
    expect(plan.adjustmentIds.length, 1);
    expect(plan.byAccount, {'Caja': -2000});
    await MoneyProRepairer(repo).apply(plan);
    expect(await bal(), good - 500, reason: 'el saldo no cambia: se quitan la plantilla y su compensación');
    final adjustments = await (db.select(db.txns)..where((t) => t.kind.equals('adjustment') & t.deletedAt.isNull() & t.jarId.equals(r.jarId))).get();
    expect(adjustments.where((t) => t.importSource == null), isEmpty);
    expect((await MoneyProRepairer(repo).plan(r.jarId, b)).isEmpty, isTrue, reason: 'repetirlo no hace nada');
    await db.close();
  });

  test('reparar cuando se pulsó «Ajustar a los saldos de Money Pro» (que corrige el saldo inicial)', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    await repo.ensureDefaultJar('es');
    final b = await MoneyProBackup.parse(await fakeBackup(dir), tempDir: dir);
    final r = await MoneyProImporter(repo).run(b, const ImportOptions(jarName: 'Prueba', locale: 'es'));
    final caja = await (db.select(db.accounts)..where((a) => a.jarId.equals(r.jarId) & a.name.equals('Caja'))).getSingle();
    Future<int> bal() async => (await repo.watchAccounts(r.jarId).first).firstWhere((x) => x.account.id == caja.id).balanceMinor;
    final good = await bal();
    final cat = await (db.select(db.categories)..where((c) => c.jarId.equals(r.jarId) & c.name.equals('Comida'))).getSingle();
    final old = await repo.addIncomeExpense(jarId: r.jarId, kind: 'expense', accountId: caja.id, currency: 'EUR', split: [(cat.id, 2000)], date: '2025-05-01');
    await db.customStatement("UPDATE transactions SET import_source = 'moneypro', import_ref = 'tplan' WHERE id = ?", [old]);
    await repo.adjustOpening(jarId: r.jarId, accountId: caja.id, diff: 2000, currency: 'EUR'); // lo que hacía el botón
    expect(await bal(), good);
    final plan = await MoneyProRepairer(repo).plan(r.jarId, b);
    expect(plan.txnIds, [old]);
    expect(plan.adjustmentIds, isEmpty);
    expect(plan.openingFix, {caja.id: -2000});
    await MoneyProRepairer(repo).apply(plan);
    expect(await bal(), good);
    final opening = await db.customSelect("SELECT SUM(l.amount_minor) AS v FROM transaction_lines l JOIN transactions t ON t.id = l.transaction_id WHERE l.account_id = ? AND t.kind = 'opening' AND t.deleted_at IS NULL", variables: [Variable.withString(caja.id)]).getSingle();
    expect(opening.read<int>('v'), 100000, reason: 'vuelve a ser el saldo inicial de Money Pro');
    await db.close();
  });

  test('iconos por nombre: «Automóvil» es un coche, no un móvil', () {
    expect(guessIcon('Automóvil', 'expense'), 'car');
    expect(guessIcon('Móvil', 'expense'), 'phone');
  });

  test('reparar: pone las cuentas por defecto de Money Pro a lo importado antes de la 0.8.5', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    await repo.ensureDefaultJar('es');
    final b = await MoneyProBackup.parse(await fakeBackup(dir), tempDir: dir);
    final r = await MoneyProImporter(repo).run(b, const ImportOptions(jarName: 'Prueba', locale: 'es'));
    expect((await MoneyProRepairer(repo).plan(r.jarId, b)).isEmpty, isTrue, reason: 'recién importado ya las tiene');
    // Como lo dejaba la 0.8.4: sin cuentas por defecto; y una que el usuario eligió a mano.
    await db.customStatement('UPDATE categories SET default_account_id = NULL');
    final cats = {for (final c in await (db.select(db.categories)..where((c) => c.jarId.equals(r.jarId))).get()) c.name: c};
    final accs = {for (final a in await (db.select(db.accounts)..where((a) => a.jarId.equals(r.jarId))).get()) a.name: a};
    await repo.setCategoryAccount(cats['Combustible']!.id, accs['Fondo']!.id);
    final plan = await MoneyProRepairer(repo).plan(r.jarId, b);
    expect(plan.isEmpty, isFalse);
    expect(plan.categoryAccounts, {cats['Vehículo']!.id: accs['Caja']!.id}, reason: 'la elegida a mano no se toca');
    await MoneyProRepairer(repo).apply(plan);
    final after = {for (final c in await (db.select(db.categories)..where((c) => c.jarId.equals(r.jarId))).get()) c.name: c.defaultAccountId};
    expect(after['Vehículo'], accs['Caja']!.id);
    expect(after['Combustible'], accs['Fondo']!.id);
    expect((await MoneyProRepairer(repo).plan(r.jarId, b)).isEmpty, isTrue);
    await db.close();
  });

  test('copias de Money Pro sin la columna de cuenta por defecto también se leen', () async {
    final bytes = await fakeBackup(dir);
    final b = await MoneyProBackup.parse(bytes, tempDir: dir);
    expect(b.categories.firstWhere((c) => c.id == 'fuel').defaultAccountId, 'usd');
    expect(b.categories.firstWhere((c) => c.id == 'food').defaultAccountId, isNull);
  });
}
