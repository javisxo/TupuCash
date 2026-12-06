import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:sqlite3/sqlite3.dart' as s3;
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/import/csv_import.dart';
import 'package:tupucash/import/monefy_backup.dart';

/// Copia de Monefy inventada con su esquema real (cuentas con saldo inicial, categorías, movimientos y una
/// transferencia), cifrada igual que la de la app.
Future<Uint8List> fakeMonefyBackup(Directory dir) async {
  final path = '${dir.path}/plain.sqlite';
  final db = s3.sqlite3.open(path);
  db.execute('''
    CREATE TABLE `categories` (`categoryIcon` INTEGER , `categoryType` VARCHAR , `disabledOn` BIGINT , `imageName` VARCHAR , `title` VARCHAR , `deletedOn` BIGINT , `_id` VARCHAR , `localHashCode` INTEGER , `remoteHashCode` INTEGER , 'hashCode' INTEGER DEFAULT '0', PRIMARY KEY (`_id`) );
    CREATE TABLE `transactions` (`account_id` VARCHAR DEFAULT '10000000-0000-0000-0000-000000000001' , `amount` VARCHAR DEFAULT '0' , `amountCents` BIGINT DEFAULT 0 , `category_id` VARCHAR , `createdOn` BIGINT , `note` VARCHAR , `scheduleId` VARCHAR , `deletedOn` BIGINT , `_id` VARCHAR , `localHashCode` INTEGER , `remoteHashCode` INTEGER , 'hashCode' INTEGER DEFAULT '0', PRIMARY KEY (`_id`) );
    CREATE TABLE `accounts` (`createdOn` BIGINT , `currencyId` INTEGER , `disabledOn` BIGINT , `icon` INTEGER , `initialAmount` VARCHAR DEFAULT '0' , `initialAmountCents` BIGINT DEFAULT 0 , `isIncludedInTotalBalance` SMALLINT DEFAULT 0 , `title` VARCHAR , `deletedOn` BIGINT , `_id` VARCHAR , `localHashCode` INTEGER , `remoteHashCode` INTEGER , 'hashCode' INTEGER DEFAULT '0', PRIMARY KEY (`_id`) );
    CREATE TABLE `transfers` (`accountFrom` VARCHAR , `accountTo` VARCHAR , `amount` VARCHAR DEFAULT '0' , `amountCents` BIGINT DEFAULT 0 , `createdOn` BIGINT , `note` VARCHAR , `deletedOn` BIGINT , `_id` VARCHAR , `localHashCode` INTEGER , `remoteHashCode` INTEGER , 'hashCode' INTEGER DEFAULT '0', PRIMARY KEY (`_id`) );
    CREATE TABLE `Currency` (`_id` INTEGER , `alphabeticCode` VARCHAR , `isBase` SMALLINT , `localHashCode` INTEGER , `minorUnits` INTEGER , `name` VARCHAR , `numericCode` INTEGER , `remoteHashCode` INTEGER , `symbol` VARCHAR , PRIMARY KEY (`_id`) );
    INSERT INTO Currency VALUES (978, 'EUR', 1, 0, 2, 'Euro', 978, 0, '€');
    INSERT INTO accounts (createdOn, currencyId, initialAmount, initialAmountCents, title, _id) VALUES
      (0, 978, '1823.17', 182317, 'Arquia', 'a1'), (0, 978, '0', 0, 'Efectivo', 'a2'), (0, 978, '50', 5000, 'Hucha', 'a3'),
      (0, 978, '0', 0, 'Borrada', 'a4');
    UPDATE accounts SET deletedOn = 1 WHERE _id = 'a4';
    INSERT INTO categories (categoryType, title, _id) VALUES ('Expense', 'Comida', 'c1'), ('Income', 'Depósitos', 'c2');
  ''');
  final d1 = DateTime(2026, 4, 9, 12).millisecondsSinceEpoch, d2 = DateTime(2026, 5, 2, 9).millisecondsSinceEpoch;
  db.execute('''INSERT INTO transactions (account_id, amount, amountCents, category_id, createdOn, note, _id) VALUES
      ('a1', '1210.11', 121011, 'c2', $d1, 'Beca', 't1'),
      ('a1', '2984.56', 298456, 'c1', $d2, '', 't2'),
      ('a2', '5', 500, 'c1', $d2, '', 't3'),
      ('a1', '99', 9900, 'c1', $d2, 'borrado', 't4'),
      ('a4', '7', 700, 'c1', $d2, '', 't5')''');
  db.execute("UPDATE transactions SET deletedOn = 1 WHERE _id = 't4'");
  db.execute("INSERT INTO transfers (accountFrom, accountTo, amount, amountCents, createdOn, note, _id) VALUES ('a1', 'a2', '20', 2000, $d2, 'Cajero', 'x1')");
  db.close();
  final plain = await File(path).readAsBytes();
  // AES-128-ECB con relleno PKCS#7, como Monefy.
  final pad = 16 - plain.length % 16;
  final padded = Uint8List(plain.length + pad)..setAll(0, plain)..fillRange(plain.length, plain.length + pad, pad);
  final aes = AESEngine()..init(true, KeyParameter(Uint8List.fromList(utf8.encode('MyDifficultPassw'))));
  final out = Uint8List(padded.length);
  for (var off = 0; off < padded.length; off += 16) {
    aes.processBlock(padded, off, out, off);
  }
  return out;
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('monefy'));
  tearDown(() => dir.delete(recursive: true));

  test('copia de Monefy: descifra, lee saldos iniciales, movimientos y transferencias; sin borrados', () async {
    final bytes = await fakeMonefyBackup(dir);
    expect(MonefyBackup.decrypt(bytes), isNotNull);
    expect(MonefyBackup.decrypt(utf8.encode('date,account,category,amount\n')), isNull, reason: 'un CSV no es una copia');
    final b = (await MonefyBackup.read(bytes, tempDir: dir))!;
    expect(b.openings.keys.toSet(), {'Arquia', 'Efectivo', 'Hucha'});
    expect(b.openings['Arquia'], (1823.17, 'EUR'));
    expect(b.rows.length, 4, reason: '3 movimientos vivos y 1 transferencia');
    expect(dir.listSync().where((f) => f.path.endsWith('.sqlite') && !f.path.endsWith('plain.sqlite')), isEmpty,
        reason: 'la base descifrada no se queda en el móvil');

    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    await repo.ensureDefaultJar('es');
    final r = await CsvImporter(repo).run(b.rows, newJarName: 'Monefy', locale: 'es', transfersFromCategory: true, openings: b.openings);
    expect((r.imported, r.transfers, r.invalid), (3, 1, 0));
    final bal = {for (final x in await repo.watchAccounts(r.jarId).first) x.account.name: x.balanceMinor};
    expect(bal['Arquia'], 182317 + 121011 - 298456 - 2000, reason: 'saldo inicial + beca − gastos − transferencia, como en Monefy');
    expect(bal['Efectivo'], -500 + 2000);
    expect(bal['Hucha'], 5000, reason: 'la cuenta sin movimientos también llega, con su saldo');
    expect(bal.containsKey('Borrada'), isFalse);
    final opening = await (db.select(db.txns)..where((t) => t.kind.equals('opening'))).get();
    expect(opening.map((t) => t.date).toSet(), containsAll(['2026-04-09']), reason: 'saldo inicial en la fecha del primer movimiento');
    // Importar la misma copia otra vez en la misma hucha no duplica nada.
    final again = await CsvImporter(repo).run(b.rows, jarId: r.jarId, locale: 'es', transfersFromCategory: true, openings: b.openings);
    expect((again.imported, again.transfers, again.duplicates), (0, 0, 4), reason: 'tampoco la transferencia');
    final bal2 = {for (final x in await repo.watchAccounts(r.jarId).first) x.account.name: x.balanceMinor};
    expect(bal2['Arquia'], bal['Arquia'], reason: 'el saldo inicial se fija, no se suma otra vez');
    await db.close();
  });
}
