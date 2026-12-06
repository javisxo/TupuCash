// Prueba el importador con una copia real de Money Pro, sin guardarla en el repo.
// Uso: MONEYPRO_BACK=/ruta/al/fichero.back flutter test tool/import_real_test.dart
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/core/money.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/import/money_pro.dart';
import 'package:tupucash/import/money_pro_import.dart';

void main() {
  final path = Platform.environment['MONEYPRO_BACK'];
  test('importar copia real', () async {
    final b = await MoneyProBackup.parse(await File(path!).readAsBytes(), tempDir: Directory.systemTemp);
    print('Perfil: ${b.profileName} · moneda ${b.baseCurrency}');
    print('Cuentas ${b.accounts.length} · categorías ${b.categories.length} (usadas ${b.usedCategoryIds.length}) · '
        'movimientos ${b.transactions.length} · no soportados ${b.unsupported} · fotos ${b.attachments}');
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    final r = await MoneyProImporter(repo).run(b, const ImportOptions(jarName: 'Personal', locale: 'es'));
    print('Importado: ${r.accounts} cuentas, ${r.categories} categorías, ${r.transactions} movimientos');
    final lines = await db.select(db.txnLines).get();
    final byTxn = <String, int>{};
    for (final l in lines) {
      byTxn[l.transactionId] = (byTxn[l.transactionId] ?? 0) + l.baseMinor;
    }
    print('Transacciones descuadradas: ${byTxn.values.where((v) => v != 0).length}');
    print('Programados: ${r.schedules}');
    for (final v in (await repo.watchTxns(r.jarId, '2026-12-02', '2027-03-01').first).where((v) => v.txn.status == 'planned')) {
      print('  ${v.txn.date} ${v.txn.kind.padRight(8)} ${Money.format(v.displayMinor, v.currency)} ${v.category?.name ?? ''} ${v.account?.name} → ${v.toAccount?.name ?? ''}');
    }
    for (final m in r.mismatches) {
      print('  ✗ ${m.account}: Money Pro ${Money.format(m.expectedMinor, m.currency)} · TupuCash ${Money.format(m.actualMinor, m.currency)}');
    }
    if (r.mismatches.isEmpty) print('  ✓ Todos los saldos cuadran');
    for (final a in await repo.watchAccounts(r.jarId).first) {
      print('  ${a.account.name.padRight(18)} ${a.account.group.padRight(10)} ${Money.format(a.balanceMinor, a.account.currency)}');
    }
    await db.close();
  }, skip: path == null ? 'MONEYPRO_BACK no definido' : false);
}
