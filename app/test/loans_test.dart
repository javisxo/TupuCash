import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/loans.dart';
import 'package:tupucash/data/repository.dart';

void main() {
  test('cuota fija y cuadro de amortización (sistema francés)', () {
    expect(loanPayment(1000000, 5, 12), 85607, reason: '10.000 € al 5 % en 12 meses: 856,07 € al mes');
    final t = amortization(1000000, 5, 12, DateTime(2027, 1, 5));
    expect(t.length, 12);
    expect(t.first.interest, 4167, reason: '10.000 × 5 % / 12');
    expect(t.fold(0, (a, c) => a + c.principal), 1000000, reason: 'se devuelve todo el capital');
    expect(t.last.pendingAfter, 0);
    expect(t[1].date, DateTime(2027, 2, 5));
    expect(amortization(120000, 0, 12, DateTime(2027, 1, 1)).first.payment, 10000, reason: 'sin intereses');
  });

  test('préstamo sobre un pasivo: deuda, cuotas programadas (capital + intereses) y las vencidas apuntadas', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    final jar = await repo.ensureDefaultJar('es');
    final bank = await (db.select(db.accounts)..where((a) => a.name.equals('Banco'))).getSingle();
    final mortgage = await repo.createAccount(jarId: jar, name: 'Hipoteca', group: 'liability', currency: 'EUR', locale: 'es');
    final cat = await repo.createCategory(jarId: jar, kind: 'expense', name: 'Intereses');
    final loans = LoansRepo(repo);
    final first = DateTime.now().subtract(const Duration(days: 40)); // ya han vencido 2 cuotas
    await loans.save(accountId: mortgage, payFromAccountId: bank.id, pendingMinor: 1000000, ratePct: 5, months: 12,
        firstDate: '${first.year}-${first.month.toString().padLeft(2, '0')}-${first.day.toString().padLeft(2, '0')}', interestCategoryId: cat);
    final bal = {for (final b in await repo.watchAccounts(jar).first) b.account.id: b.balanceMinor};
    final t = loans.table((await loans.loanOf(mortgage))!);
    final paid = t.where((c) => !c.date.isAfter(DateTime.now())).toList();
    expect(paid.length, 2);
    expect(bal[mortgage], -1000000 + paid.fold(0, (a, c) => a + c.principal), reason: 'baja con el capital pagado');
    expect(bal[bank.id], -paid.fold(0, (a, c) => a + c.payment), reason: 'del banco sale la cuota entera');
    final planned = await (db.select(db.txns)..where((x) => x.status.equals('planned') & x.deletedAt.isNull())).get();
    expect(planned.length, (12 - 2) * 2, reason: 'el resto, programadas (capital e intereses)');
    // Quitarlo borra lo pendiente y deja lo pagado.
    await loans.remove((await loans.loanOf(mortgage))!.id);
    expect(await (db.select(db.txns)..where((x) => x.status.equals('planned') & x.deletedAt.isNull())).get(), isEmpty);
    expect(await loans.loanOf(mortgage), isNull);
    await db.close();
  });
}
