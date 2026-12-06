import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/import/csv.dart';
import 'package:tupucash/import/csv_import.dart';

/// Extracto de banco inventado: separador «;», decimales con coma, cargo/abono en columnas separadas.
const bankCsv = '''Fecha;Concepto;Cargo;Abono;Saldo
01/12/2026;NÓMINA EMPRESA;;1.850,00;2.350,00
02/12/2026;"SUPERMERCADO; CENTRO";45,30;;2.304,70
03/12/2026;GASOLINERA;60,00;;2.244,70
''';

/// Exportación de Monefy inventada (formato de columnas de la app).
const monefyCsv = '''date,account,category,amount,currency,converted amount,currency,description
04/12/2026,Cash,Food,-12.50,EUR,-12.50,EUR,Lunch
03/12/2026,Card,Salary,1500.00,EUR,1500.00,EUR,
02/12/2026,Card,To 'Cash',-100.00,EUR,-100.00,EUR,
02/12/2026,Cash,From 'Card',100.00,EUR,100.00,EUR,
01/12/2026,Card,Bills,-45.99,EUR,-45.99,EUR,Internet
''';

/// Exportación de Bluecoins inventada (cabeceras numeradas de su plantilla; transferencia en dos filas).
const bluecoinsCsv = '''(1)Type,(2)Date,(3)Item or Payee,(4)Amount,(5)Parent Category,(6)Category,(7)Account Type,(8)Account,(9)Notes,(10) Label,(11) Status
e,2026-12-04 10:31:00,Mercadona,23.40,Comida,Supermercado,Bank,Cuenta nómina,,,
i,2026-12-01 09:00:00,Empresa,1850.00,Ingresos,Nómina,Bank,Cuenta nómina,diciembre,,
t,2026-12-02 12:00:00,Ahorro,-200.00,(Transfer),(Transfer),Bank,Cuenta nómina,,,
t,2026-12-02 12:00:00,Ahorro,200.00,(Transfer),(Transfer),Bank,Hucha ahorro,,,
e,2026-12-03 20:15:00,Cena,31.5,Ocio,Restaurantes,Cash,Efectivo,cumple,,
''';

void main() {
  group('lectura', () {
    test('separador, comillas y BOM', () {
      final t = parseCsv('﻿$bankCsv');
      expect(t.delimiter, ';');
      expect(t.rows.length, 4);
      expect(t.rows[2][1], 'SUPERMERCADO; CENTRO');
      expect(parseCsv('a,b\n"x ""y""",2\n').rows[1][0], 'x "y"');
    });

    test('Latin-1 si no es UTF-8', () {
      expect(decodeCsvBytes(latin1.encode('Categoría;Importe')), 'Categoría;Importe');
      expect(decodeCsvBytes(utf8.encode('Categoría;Importe')), 'Categoría;Importe');
    });

    test('importes en todos los formatos', () {
      expect(parseAmount('1.234,56'), 1234.56);
      expect(parseAmount('1,234.56'), 1234.56);
      expect(parseAmount('-12,5'), -12.5);
      expect(parseAmount('12,50 €'), 12.5);
      expect(parseAmount('(12.50)'), -12.5);
      expect(parseAmount('+5'), 5);
      expect(parseAmount('1,234'), 1234);
      expect(parseAmount('45,30', decimalComma: true), 45.3);
      expect(parseAmount('abc'), isNull);
      // Monefy en español: punto para los miles y también para los decimales.
      expect(parseAmount('1.210.11'), 1210.11);
      expect(parseAmount('-1.210.11', decimalComma: false), -1210.11);
      expect(parseAmount('12.345.678.9'), 12345678.9);
      expect(parseAmount('1,210,11', decimalComma: true), 1210.11);
      expect(parseAmount('1.234.567'), 1234567, reason: 'grupos de 3: todo son miles');
      expect(detectDecimalComma(['1.850,00', '45,30']), isTrue);
      expect(detectDecimalComma(['1500.00', '-12.50']), isFalse);
    });

    test('fechas: formato deducido, con hora y fechas imposibles', () {
      expect(detectDateFormat(['01/12/2026', '25/12/2026']), 'dd/MM/yyyy');
      expect(detectDateFormat(['12/25/2026', '12/01/2026']), 'MM/dd/yyyy');
      expect(detectDateFormat(['2026-12-04 10:31', '2026-12-05T08:00:00']), 'yyyy-MM-dd');
      expect(parseDate('31/02/2026', 'dd/MM/yyyy'), isNull);
      expect(parseDate('04/12/26', 'dd/MM/yy'), DateTime(2026, 12, 4));
    });

    test('propuesta de columnas para un extracto de banco', () {
      final t = parseCsv(bankCsv);
      final m = guessMapping(t);
      expect(m.hasHeader, isTrue);
      expect(m.roles, [ColumnRole.date, ColumnRole.note, ColumnRole.debit, ColumnRole.credit, ColumnRole.ignore]);
      expect(m.dateFormat, 'dd/MM/yyyy');
      expect(m.decimalComma, isTrue);
      final rows = applyMapping(t, m);
      expect(rows.map((r) => r.amount), [1850.0, -45.3, -60.0]);
      expect(rows[1].note, 'SUPERMERCADO; CENTRO');
      // Guardar y recuperar la configuración.
      expect(CsvMapping.fromJson(jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>).roles, m.roles);
    });

    test('sin cabecera: busca la columna de fechas y la de importes', () {
      final t = parseCsv('2026-12-01,Pan,-1.20\n2026-12-02,Libro,-15.00\n');
      final m = guessMapping(t);
      expect(m.hasHeader, isFalse);
      expect(m.roles, [ColumnRole.date, ColumnRole.note, ColumnRole.amount]);
      expect(applyMapping(t, m).first.amount, -1.2);
    });
  });

  group('importar', () {
    late AppDatabase db;
    late Repository repo;
    late String jar;
    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = Repository(db);
      jar = await repo.ensureDefaultJar('es');
    });
    tearDown(() => db.close());

    Future<int> balance(String jarId, String name) async =>
        (await repo.watchAccounts(jarId).first).firstWhere((b) => b.account.name == name).balanceMinor;

    test('extracto a una cuenta existente, sin duplicar al repetir', () async {
      final bank = await (db.select(db.accounts)..where((a) => a.name.equals('Banco'))).getSingle();
      final t = parseCsv(bankCsv);
      final rows = applyMapping(t, guessMapping(t));
      final r1 = await CsvImporter(repo).run(rows, jarId: jar, accountId: bank.id, locale: 'es');
      expect((r1.imported, r1.duplicates, r1.newAccounts), (3, 0, 0));
      expect(await balance(jar, 'Banco'), 185000 - 4530 - 6000);
      final r2 = await CsvImporter(repo).run(rows, jarId: jar, accountId: bank.id, locale: 'es');
      expect((r2.imported, r2.duplicates), (0, 3), reason: 'importar el mismo extracto otra vez no repite nada');
      // Sin columna de categoría: van a «Otros» (la de serie) del tipo que toque.
      final cats = await (db.select(db.categories)..where((c) => c.name.equals('Otros'))).get();
      expect(cats.length, 2, reason: 'no crea otra «Otros»: usa las de gasto e ingreso que ya había');
    });

    test('Monefy: hucha nueva con cuentas, categorías y transferencias emparejadas', () async {
      final (t, m) = monefyMapping(monefyCsv)!;
      expect(m.dateFormat, 'dd/MM/yyyy');
      expect(m.decimalComma, isFalse);
      final r = await CsvImporter(repo).run(applyMapping(t, m), newJarName: 'Monefy', locale: 'es', transfersFromCategory: true);
      expect(r.jarId, isNot(jar));
      expect((r.imported, r.transfers, r.newAccounts, r.newCategories), (3, 1, 2, 3));
      expect(await balance(r.jarId, 'Cash'), -1250 + 10000);
      expect(await balance(r.jarId, 'Card'), 150000 - 10000 - 4599);
      final transfers = await (db.select(db.txns)..where((x) => x.jarId.equals(r.jarId) & x.kind.equals('transfer'))).get();
      expect(transfers.length, 1, reason: 'la pareja «From» no se importa dos veces');
    });

    test('hucha vacía', () async {
      expect(await repo.isJarEmpty(jar), isTrue, reason: 'la de serie, sin movimientos');
      final bank = await (db.select(db.accounts)..where((a) => a.name.equals('Banco'))).getSingle();
      final cat = await (db.select(db.categories)..where((c) => c.name.equals('Comida') & c.parentId.isNull())).getSingle();
      await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR', split: [(cat.id, 100)], date: '2026-12-01');
      expect(await repo.isJarEmpty(jar), isFalse);
    });
  
    test('Bluecoins: tipos, categoría padre e hija y transferencia en dos filas', () async {
      final rows = bluecoinsRows(bluecoinsCsv)!;
      expect(rows.length, 4, reason: 'la transferencia queda en una sola fila');
      final sup = rows.firstWhere((r) => r.note == 'Mercadona');
      expect((sup.amount, sup.category, sup.subcategory, sup.account), (-23.4, 'Comida', 'Supermercado', 'Cuenta nómina'));
      expect(rows.firstWhere((r) => r.note.startsWith('Empresa')).amount, 1850);
      final r = await CsvImporter(repo).run(rows, newJarName: 'Bluecoins', locale: 'es', transfersFromCategory: true);
      expect((r.imported, r.transfers, r.newAccounts), (3, 1, 3));
      expect(await balance(r.jarId, 'Cuenta nómina'), 185000 - 2340 - 20000);
      expect(await balance(r.jarId, 'Hucha ahorro'), 20000);
      expect(await balance(r.jarId, 'Efectivo'), -3150);
    });
});
}
