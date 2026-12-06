import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tupucash/data/budget.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/reports.dart';
import 'package:tupucash/data/repository.dart';

void main() {
  group('Period', () {
    test('desplazar meses, trimestres y años completos', () {
      final m = Period.month(DateTime(2026, 1, 15));
      expect((m.shift(-1).fromKey, m.shift(-1).toKey), ('2025-12-01', '2025-12-31'));
      final q = Period.quarter(DateTime(2026, 5, 2));
      expect((q.fromKey, q.toKey), ('2026-04-01', '2026-06-30'));
      expect((q.shift(1).fromKey, q.shift(1).toKey), ('2026-07-01', '2026-09-30'));
      final y = Period.year(2026);
      expect(y.previous.fromKey, '2025-01-01');
    });
    test('periodos del presupuesto: semana (lunes), semestre y desplazamientos', () {
      final w = BudgetKind.week.periodOf(DateTime(2026, 12, 4)); // viernes
      expect((w.fromKey, w.toKey), ('2026-11-30', '2026-12-06'));
      final w2 = shiftBudgetPeriod(BudgetKind.week, w, 1);
      expect((w2.fromKey, w2.toKey), ('2026-12-07', '2026-12-13'));
      final h = BudgetKind.half.periodOf(DateTime(2026, 8, 20));
      expect((h.fromKey, h.toKey), ('2026-07-01', '2026-12-31'));
      expect(shiftBudgetPeriod(BudgetKind.half, h, 1).fromKey, '2027-01-01');
      expect(shiftBudgetPeriod(BudgetKind.quarter, BudgetKind.quarter.periodOf(DateTime(2026, 1, 5)), -1).fromKey, '2025-10-01');
      expect(shiftBudgetPeriod(BudgetKind.year, BudgetKind.year.periodOf(DateTime(2026, 6, 1)), -1).toKey, '2025-12-31');
    });
    test('rango arbitrario se desplaza por días', () {
      final p = Period(DateTime(2026, 3, 10), DateTime(2026, 3, 19));
      expect((p.shift(1).fromKey, p.shift(1).toKey), ('2026-03-20', '2026-03-29'));
    });
  });

  late AppDatabase db;
  late Repository repo;
  late ReportsRepo rr;
  late String jar;
  late Account bank, cash;
  Future<Category> cat(String n, {bool sub = false}) =>
      (db.select(db.categories)..where((c) => c.name.equals(n) & (sub ? c.parentId.isNotNull() : c.parentId.isNull()))).getSingle();

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = Repository(db);
    rr = ReportsRepo(repo);
    jar = await repo.ensureDefaultJar('es');
    bank = await (db.select(db.accounts)..where((a) => a.name.equals('Banco'))).getSingle();
    cash = await (db.select(db.accounts)..where((a) => a.name.equals('Efectivo'))).getSingle();
    final food = await cat('Comida'), sup = await cat('Supermercado', sub: true), rest = await cat('Restaurantes', sub: true);
    final home = await cat('Casa'), salary = await cat('Salario');
    await repo.adjustOpening(jarId: jar, accountId: bank.id, diff: 100000, currency: 'EUR');
    await db.customStatement("UPDATE transactions SET date = '2026-01-01' WHERE kind = 'opening'");
    await repo.addIncomeExpense(jarId: jar, kind: 'income', accountId: bank.id, currency: 'EUR', split: [(salary.id, 150000)], date: '2026-11-01');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR',
        split: [(sup.id, 3000), (home.id, 2000)], date: '2026-11-05');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: cash.id, currency: 'EUR', split: [(rest.id, 1500)], date: '2026-11-20');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR', split: [(food.id, 500)], date: '2026-11-21');
    await repo.addIncomeExpense(jarId: jar, kind: 'expense', accountId: bank.id, currency: 'EUR', split: [(sup.id, 4000)], date: '2026-10-10');
  });
  tearDown(() => db.close());

  test('desglose: repartos, subcategorías y lo apuntado en el padre', () async {
    final b = await rr.breakdown(jar, Period.month(DateTime(2026, 11)), 'expense');
    expect(b.map((r) => (r.category.name, r.amount)), [('Comida', 5000), ('Casa', 2000)]);
    final food = b.first;
    expect(food.children.map((c) => (c.category.name, c.amount)), [('Supermercado', 3000), ('Restaurantes', 1500), ('Comida', 500)]);
    final inc = await rr.breakdown(jar, Period.month(DateTime(2026, 11)), 'income');
    expect(inc.single.amount, 150000);
  });

  test('filtro por cuentas', () async {
    final b = await rr.breakdown(jar, Period.month(DateTime(2026, 11)), 'expense', accountIds: {cash.id});
    expect(b.map((r) => (r.category.name, r.amount)), [('Comida', 1500)]);
  });

  test('serie de saldos y patrimonio', () async {
    final s = await rr.balanceSeries(jar, Period(DateTime(2026, 10, 31), DateTime(2026, 11, 30)), [bank, cash], points: 100);
    expect(s.first.$2[bank.id], 100000 - 4000);
    expect(s.last.$2[bank.id], 100000 - 4000 + 150000 - 5000 - 500);
    expect(s.last.$2[cash.id], -1500);
  });

  test('CSV con separador ; y decimales con coma', () async {
    final views = await rr.txns(jar, Period.month(DateTime(2026, 11)));
    final csv = ReportsRepo.toCsv(views, category: (v) => v.category?.name ?? '');
    expect(csv.split('\n').first, 'Fecha;Tipo;Categoría;Cuenta;Hacia;Nota;Importe;Moneda;Estado');
    expect(csv, contains('2026-11-01;income;Salario;Banco;;;1500,00;EUR;paid'));
  });

  test('presupuesto: gastado, límite y arrastre', () async {
    final food = await cat('Comida');
    await repo.setBudget(jarId: jar, categoryId: food.id, amountMinor: 6000, rollover: true);
    await db.customStatement("UPDATE budget_items SET valid_from = '2026-10-01'");
    final nov = await computeBudget(repo, jar, DateTime(2026, 11));
    final line = nov.expenses.firstWhere((l) => l.category.id == food.id);
    expect(line.spent, 5000);
    expect(line.carry, 6000 - 4000, reason: 'en octubre sobraron 20 €');
    expect(line.left, 6000 + 2000 - 5000);
    expect(nov.expenses.first.category.id, food.id, reason: 'las que tienen límite van primero');
    // Sin arrastre
    await repo.setBudget(jarId: jar, categoryId: food.id, rollover: false);
    final nov2 = await computeBudget(repo, jar, DateTime(2026, 11));
    expect(nov2.expenses.firstWhere((l) => l.category.id == food.id).carry, 0);
    // Quitar límite
    await repo.setBudget(jarId: jar, categoryId: food.id);
    expect(await repo.budgetItems(jar), isEmpty);
  });

  test('presupuesto por trimestre y por semana: límite escalado y gasto del periodo', () async {
    final food = await cat('Comida');
    await repo.setBudget(jarId: jar, categoryId: food.id, amountMinor: 6000);
    await db.customStatement("UPDATE budget_items SET valid_from = '2026-10-01'");
    final q = await computeBudgetFor(repo, jar, BudgetKind.quarter, BudgetKind.quarter.periodOf(DateTime(2026, 11, 1)));
    final ql = q.expenses.firstWhere((l) => l.category.id == food.id);
    expect(ql.budget, 18000, reason: '3 meses × 60 €');
    expect(ql.spent, 4000 + 5000, reason: 'octubre + noviembre');
    final w = await computeBudgetFor(repo, jar, BudgetKind.week, BudgetKind.week.periodOf(DateTime(2026, 11, 3)));
    expect(w.expenses.firstWhere((l) => l.category.id == food.id).budget, (6000 * 12 / 52).round());
    final hist = await budgetHistoryFor(repo, jar, BudgetKind.quarter, BudgetKind.quarter.periodOf(DateTime(2026, 11, 1)));
    expect(hist.length, 9);
    expect(hist.last.$1.fromKey, '2026-10-01');
    expect(hist[hist.length - 2].$1.fromKey, '2026-07-01');
  });

  test('mensual: ingresos, gastos, tasa de ahorro y por categoría', () async {
    final m = await rr.monthly(jar, Period(DateTime(2026, 10, 1), DateTime(2026, 11, 30)));
    expect(m.map((x) => (x.month.month, x.income, x.expense)), [(10, 0, 4000), (11, 150000, 7000)]);
    expect(m.last.savingsRate, closeTo((150000 - 7000) / 150000, 1e-9));
    expect(m.first.savingsRate, isNull, reason: 'sin ingresos no hay tasa');
    final food = await cat('Comida');
    expect(m.last.expenseByRoot[food.id], 3000 + 1500 + 500);
  });

  test('flujo de caja: entra y sale; los traspasos entre cuentas corrientes no cuentan', () async {
    await repo.addTransfer(jarId: jar, fromAccountId: bank.id, toAccountId: cash.id, amountMinor: 10000, currency: 'EUR', date: '2026-11-10');
    final fund = await repo.createAccount(jarId: jar, name: 'Fondo', group: 'investment', currency: 'EUR', locale: 'es');
    await repo.addTransfer(jarId: jar, fromAccountId: bank.id, toAccountId: fund, amountMinor: 20000, currency: 'EUR', date: '2026-11-11');
    final f = await rr.cashFlow(jar, Period.month(DateTime(2026, 11)), [bank, cash]);
    expect(f.single.$2, 150000);
    expect(f.single.$3, 5000 + 1500 + 500 + 20000, reason: 'gastos y lo que sale a inversión; no el traspaso Banco → Efectivo');
  });

  test('intereses: los de cuentas remuneradas y los de categorías de intereses', () async {
    final interes = await repo.createCategory(jarId: jar, kind: 'income', name: 'Intereses');
    await repo.addIncomeExpense(jarId: jar, kind: 'income', accountId: bank.id, currency: 'EUR', split: [(interes, 321)], date: '2026-11-30');
    final (months, byAcc) = await rr.interest(jar, Period(DateTime(2026, 10, 1), DateTime(2026, 11, 30)));
    expect(months.map((x) => x.$2), [0, 321]);
    expect(byAcc, {bank.id: 321});
  });

  test('inversión: valor, aportado, ganancia y rentabilidad anualizada', () async {
    final fund = await repo.createAccount(jarId: jar, name: 'Fondo', group: 'investment', currency: 'EUR', locale: 'es');
    await repo.addTransfer(jarId: jar, fromAccountId: bank.id, toAccountId: fund, amountMinor: 100000, currency: 'EUR', date: '2025-12-01');
    final acc = await (db.select(db.accounts)..where((a) => a.id.equals(fund))).getSingle();
    await repo.adjustBalance(jarId: jar, accountId: fund, targetMinor: 110000, currentMinor: 100000, currency: 'EUR');
    await db.customStatement("UPDATE transactions SET date = '2026-12-01' WHERE kind = 'adjustment'");
    final r = await rr.investment(acc, '2026-12-01');
    expect((r.value, r.invested, r.gain), (110000, 100000, 10000));
    expect(r.annualized, closeTo(0.10, 0.001), reason: 'un 10 % en un año');
  });

  test('inversión como gasto (ajuste de la hucha): informes, presupuesto y totales', () async {
    final fund = await repo.createAccount(jarId: jar, name: 'Fondo', group: 'investment', currency: 'EUR', locale: 'es');
    await repo.addTransfer(jarId: jar, fromAccountId: bank.id, toAccountId: fund, amountMinor: 20000, currency: 'EUR', date: '2026-11-15');
    await repo.addTransfer(jarId: jar, fromAccountId: bank.id, toAccountId: cash.id, amountMinor: 5000, currency: 'EUR', date: '2026-11-16');
    final nov = Period.month(DateTime(2026, 11));
    expect((await rr.breakdown(jar, nov, 'expense')).any((c) => c.category.id == Repository.investmentCategoryId), isFalse, reason: 'por defecto, no');
    await repo.setInvestmentAsExpense(jar, true);
    final b = await rr.breakdown(jar, nov, 'expense', investmentName: 'Inversión');
    expect(b.firstWhere((c) => c.category.id == Repository.investmentCategoryId).amount, 20000, reason: 'el traspaso a Efectivo no cuenta');
    final m = await rr.monthly(jar, nov);
    expect(m.single.expense, 7000 + 20000);
    final budget = await computeBudgetFor(repo, jar, BudgetKind.month, nov);
    expect(budget.spent, 7000 + 20000);
    final totals = await repo.watchTotals(jar, nov.fromKey, nov.toKey).first;
    expect(totals.expense, 7000 + 20000);
  });
}
