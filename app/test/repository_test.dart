import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';

void main() {
  late AppDatabase db;
  late Repository repo;
  late String jar;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = Repository(db);
    jar = await repo.ensureDefaultJar('es');
  });
  tearDown(() => db.close());

  Future<Account> account(String name) =>
      (db.select(db.accounts)..where((a) => a.name.equals(name))).getSingle();
  Future<Category> category(String name, {String kind = 'expense'}) =>
      (db.select(db.categories)..where((c) => c.name.equals(name) & c.kind.equals(kind) & c.parentId.isNull()))
          .getSingle();
  Future<int> balance(String accountId) async =>
      (await repo.watchAccounts(jar).first).firstWhere((b) => b.account.id == accountId).balanceMinor;

  test('la hucha inicial trae cuentas, categorías genéricas y de sistema', () async {
    expect(await repo.ensureDefaultJar('es'), jar, reason: 'no crea una segunda hucha');
    final accounts = await db.select(db.accounts).get();
    expect(accounts.map((a) => a.name), ['Efectivo', 'Banco']);
    final cats = await db.select(db.categories).get();
    expect(cats.where((c) => c.kind == 'expense' && c.parentId == null).length, 12);
    expect(cats.where((c) => c.kind == 'income' && c.parentId == null).length, 6);
    expect(cats.where((c) => c.systemKey != null).map((c) => c.systemKey), containsAll(['opening', 'adjustment']));
  });

  test('las líneas de cada transacción cuadran a cero', () async {
    final bank = await account('Banco');
    final food = await category('Comida');
    final home = await category('Casa');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(food.id, 3000), (home.id, 2000)], date: '2026-12-03');
    final lines = await db.select(db.txnLines).get();
    expect(lines.length, 3);
    expect(lines.fold<int>(0, (a, l) => a + l.baseMinor), 0);
    expect(await balance(bank.id), -5000);
  });

  test('saldos: saldo inicial, gasto, ingreso, transferencia y ajuste', () async {
    final bank = await account('Banco');
    final cash = await account('Efectivo');
    final salary = await category('Salario', kind: 'income');
    final food = await category('Comida');

    final wirex = await repo.createAccount(jarId: jar, name: 'Wirex', group: 'available', currency: 'EUR',
        openingMinor: 10000, locale: 'es');
    expect(await balance(wirex), 10000);

    await repo.addIncomeExpense(jarId: jar, kind: 'income', accountId: bank.id, currency: 'EUR',
        split: [(salary.id, 150000)], date: '2026-12-01');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(food.id, 2460)], date: '2026-12-03');
    await repo.addTransfer(jarId: jar, fromAccountId: bank.id, toAccountId: cash.id, amountMinor: 5000,
        currency: 'EUR', date: '2026-12-03');

    expect(await balance(bank.id), 150000 - 2460 - 5000);
    expect(await balance(cash.id), 5000);

    await repo.adjustBalance(jarId: jar, accountId: cash.id, targetMinor: 4200, currentMinor: 5000, currency: 'EUR');
    expect(await balance(cash.id), 4200);
  });

  test('las planificadas no cuentan en el saldo', () async {
    final bank = await account('Banco');
    final food = await category('Comida');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(food.id, 999)], date: '2026-12-20', status: 'planned');
    expect(await balance(bank.id), 0);
  });

  test('borrar y restaurar una transacción', () async {
    final bank = await account('Banco');
    final food = await category('Comida');
    final id = await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(food.id, 1000)], date: '2026-12-03');
    await repo.deleteTxn(id);
    expect(await balance(bank.id), 0);
    expect(await repo.watchTxns(jar, '2026-12-01', '2026-12-31').first, isEmpty);
    await repo.restoreTxn(id);
    expect(await balance(bank.id), -1000);
  });

  test('totales del periodo e inversión como gasto', () async {
    final bank = await account('Banco');
    final food = await category('Comida');
    final salary = await category('Salario', kind: 'income');
    final inv = await repo.createAccount(jarId: jar, name: 'Fondos', group: 'asset', currency: 'EUR', locale: 'es');
    await (db.update(db.accounts)..where((a) => a.id.equals(inv)))
        .write(const AccountsCompanion(subtype: Value('investment')));

    await repo.addIncomeExpense(jarId: jar, kind: 'income', accountId: bank.id, currency: 'EUR',
        split: [(salary.id, 100000)], date: '2026-12-01');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(food.id, 2000)], date: '2026-12-02');
    await repo.addTransfer(jarId: jar, fromAccountId: bank.id, toAccountId: inv, amountMinor: 22500,
        currency: 'EUR', date: '2026-12-02');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(food.id, 700)], date: '2026-11-30');

    final t = await repo.watchTotals(jar, '2026-12-01', '2026-12-31').first;
    expect(t.income, 100000);
    expect(t.expense, 2000, reason: 'por defecto invertir no es gasto');

    final t2 = await repo.watchTotals(jar, '2026-12-01', '2026-12-31', investmentAsExpense: true).first;
    expect(t2.expense, 2000 + 22500);
  });

  test('vista de movimientos: categoría, subcategoría, cuentas y signo', () async {
    final bank = await account('Banco');
    final cash = await account('Efectivo');
    final sub = await (db.select(db.categories)..where((c) => c.name.equals('Supermercado'))).getSingle();
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(sub.id, 2460)], date: '2026-12-03', note: 'Compra semanal');
    await repo.addTransfer(jarId: jar, fromAccountId: bank.id, toAccountId: cash.id, amountMinor: 5000,
        currency: 'EUR', date: '2026-12-02');

    final views = await repo.watchTxns(jar, '2026-12-01', '2026-12-31').first;
    expect(views.length, 2);
    final exp = views.first;
    expect(exp.category!.name, 'Supermercado');
    expect(exp.parentCategory!.name, 'Comida');
    expect(exp.account!.name, 'Banco');
    expect(exp.displayMinor, -2460);
    final trf = views.last;
    expect(trf.account!.name, 'Banco');
    expect(trf.toAccount!.name, 'Efectivo');
    expect(trf.displayMinor, 5000);
  });

  test('borrar categoría con subcategorías mueve movimientos y programados', () async {
    final bank = await account('Banco');
    final food = await category('Comida');
    final other = await category('Otros');
    final sub = await (db.select(db.categories)..where((c) => c.name.equals('Supermercado'))).getSingle();
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR', split: [(sub.id, 1000)], date: '2026-12-01');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR', split: [(food.id, 500)], date: '2026-12-01');
    await repo.createSchedule(jarId: jar, kind: 'expense', accountId: bank.id, categoryId: sub.id, amountMinor: 100, startDate: '2030-01-01');
    final before = await balance(bank.id);
    await repo.deleteCategory(food.id, moveToId: other.id);
    final cats = await repo.watchCategories(jar).first;
    expect(cats.any((c) => c.id == food.id || c.id == sub.id), isFalse);
    final lines = await (db.select(db.txnLines)..where((l) => l.categoryId.isNotNull())).get();
    expect(lines.where((l) => l.categoryId == other.id).length, 2);
    expect((await db.select(db.schedules).getSingle()).categoryId, other.id);
    expect(await balance(bank.id), before);
  });

  test('editar y archivar categoría', () async {
    final food = await category('Comida');
    await repo.updateCategory(food.id, name: 'Comer', icon: 'pizza', color: 4);
    await repo.setCategoryArchived(food.id, true);
    expect((await repo.watchCategories(jar).first).any((c) => c.id == food.id), isFalse, reason: 'archivada: no sale al apuntar');
    final all = await repo.watchAllCategories(jar).first;
    final c = all.firstWhere((c) => c.id == food.id);
    expect((c.name, c.icon, c.color, c.archivedAt != null), ('Comer', 'pizza', 4, true));
  });

  test('categorías recientes para favoritas', () async {
    final bank = await account('Banco');
    final food = await category('Comida');
    final home = await category('Casa');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(food.id, 100)], date: '2026-12-01');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(home.id, 100)], date: '2026-12-01');
    expect(await repo.recentCategoryIds(jar, 'expense'), [home.id, food.id]);
  });

  test('borrar cuenta: se van sus movimientos, transferencias, programados e interés', () async {
    final bank = await account('Banco');
    final cash = await account('Efectivo');
    final food = await category('Comida');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(food.id, 1000)], date: '2026-12-01');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: cash.id, currency: 'EUR',
        split: [(food.id, 300)], date: '2026-12-01');
    await repo.addTransfer(jarId: jar, fromAccountId: bank.id, toAccountId: cash.id, amountMinor: 5000, currency: 'EUR', date: '2026-12-02');
    await repo.createSchedule(jarId: jar, kind: 'expense', accountId: bank.id, categoryId: food.id, amountMinor: 900, startDate: '2027-01-01');
    await repo.createSchedule(jarId: jar, kind: 'transfer', accountId: cash.id, toAccountId: bank.id, amountMinor: 100, startDate: '2027-01-01');
    await repo.setInterestRule(jarId: jar, accountId: bank.id, rate: '2', rateType: 'apy', frequency: 'monthly', payDay: 1,
        compound: true, basis: 'average', withholdingPct: '19', autoConfirm: false);
    expect(await balance(cash.id), 4700);
    expect(await repo.accountTxnCount(bank.id), 2);

    await repo.deleteAccount(bank.id);

    final accounts = await repo.watchAccounts(jar).first;
    expect(accounts.map((b) => b.account.name), ['Efectivo']);
    expect(await balance(cash.id), -300, reason: 'la transferencia desaparece también de Efectivo');
    final live = await (db.select(db.txns)..where((t) => t.deletedAt.isNull())).get();
    expect(live.length, 1);
    final lines = await (db.select(db.txnLines)..where((l) => l.deletedAt.isNull())).get();
    expect(lines.any((l) => l.accountId == bank.id), isFalse);
    expect(await (db.select(db.schedules)..where((x) => x.deletedAt.isNull())).get(), isEmpty);
    expect(await (db.select(db.interestRules)..where((x) => x.deletedAt.isNull())).get(), isEmpty);
  });

  test('borrar hucha borra también programados, intereses y presupuesto', () async {
    final bank = await account('Banco');
    final food = await category('Comida');
    await repo.createSchedule(jarId: jar, kind: 'expense', accountId: bank.id, categoryId: food.id, amountMinor: 900, startDate: '2027-01-01');
    await repo.setBudget(jarId: jar, categoryId: food.id, amountMinor: 30000);
    await repo.deleteJar(jar);
    expect(await (db.select(db.schedules)..where((x) => x.deletedAt.isNull())).get(), isEmpty);
    expect(await (db.select(db.budgetItems)..where((x) => x.deletedAt.isNull())).get(), isEmpty);
    expect(await (db.select(db.accounts)..where((x) => x.deletedAt.isNull())).get(), isEmpty);
  });
}
