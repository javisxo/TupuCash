import 'package:drift/drift.dart';

import '../core/ids.dart';
import 'db.dart';
import 'reports.dart' show Period;
import 'repository.dart';

class BudgetLine {
  final Category category;
  final int budget; // 0 = sin límite
  final int spent;
  final int carry; // arrastrado de meses anteriores (+ sobra, − exceso)
  const BudgetLine(this.category, this.budget, this.spent, this.carry);

  int get available => budget + carry;
  int get left => available - spent;
  bool get hasBudget => budget > 0;
}

class BudgetMonth {
  final DateTime month; // inicio del periodo
  final List<BudgetLine> expenses;
  final List<BudgetLine> income;
  final Period? period;
  const BudgetMonth(this.month, this.expenses, this.income, [this.period]);

  int get spent => expenses.fold(0, (a, l) => a + l.spent);
  int get budget => expenses.fold(0, (a, l) => a + l.available);
  int get received => income.fold(0, (a, l) => a + l.spent);
  int get incomeBudget => income.fold(0, (a, l) => a + l.available);
}

/// Tamaño del periodo del presupuesto. Los límites se guardan por mes y se escalan.
enum BudgetKind { week, month, quarter, half, year }

extension BudgetKindX on BudgetKind {
  /// Periodo de este tipo que contiene [d].
  Period periodOf(DateTime d) => switch (this) {
        BudgetKind.week => () {
            final day = DateTime(d.year, d.month, d.day);
            final monday = addDays(day, -(day.weekday - 1));
            return Period(monday, addDays(monday, 6));
          }(),
        BudgetKind.month => Period.month(d),
        BudgetKind.quarter => Period.quarter(d),
        BudgetKind.half => () {
            final h = (d.month - 1) ~/ 6;
            return Period(DateTime(d.year, h * 6 + 1, 1), DateTime(d.year, h * 6 + 7, 0));
          }(),
        BudgetKind.year => Period.year(d.year),
      };

  /// Cuántos límites mensuales caben en el periodo (una semana = 12/52 de mes).
  double get factor => switch (this) {
        BudgetKind.week => 12 / 52,
        BudgetKind.month => 1,
        BudgetKind.quarter => 3,
        BudgetKind.half => 6,
        BudgetKind.year => 12,
      };

  /// Barras de historia que se muestran.
  int get history => switch (this) { BudgetKind.year => 5, _ => 9 };
}

(String, String) monthKeys(DateTime m) => (dateKey(DateTime(m.year, m.month, 1)), dateKey(DateTime(m.year, m.month + 1, 0)));

/// Presupuesto de un mes (atajo de [computeBudgetFor]).
Future<BudgetMonth> computeBudget(Repository repo, String jarId, DateTime month) =>
    computeBudgetFor(repo, jarId, BudgetKind.month, Period.month(month));

/// Presupuesto de un periodo: categorías raíz con límite o con movimientos, gastado y arrastre.
/// El límite es el mensual × [BudgetKind.factor]. El arrastre (si está activado) es el acumulado
/// hasta el primer mes del periodo; en semanas no se aplica.
Future<BudgetMonth> computeBudgetFor(Repository repo, String jarId, BudgetKind kind, Period p, {String investmentName = 'Inversión'}) async {
  final db = repo.db;
  final cats = {
    for (final c in await (db.select(db.categories)
          ..where((c) => c.jarId.equals(jarId) & c.deletedAt.isNull() & c.parentId.isNull())
          ..orderBy([(c) => OrderingTerm.asc(c.sortOrder)]))
        .get())
      c.id: c,
  };
  final items = {for (final b in await repo.budgetItems(jarId)) b.categoryId: b};
  final from = p.fromKey, to = p.toKey;
  final spent = await repo.spentByRoot(jarId, from, to);
  final firstMonth = DateTime(p.from.year, p.from.month);

  Future<int> carryFor(BudgetItem b) async {
    if (!b.rollover || kind == BudgetKind.week) return 0;
    var carry = 0;
    var m = parseDateKey(b.validFrom);
    while (DateTime(m.year, m.month).isBefore(firstMonth)) {
      final (f, t) = monthKeys(m);
      final s = (await repo.spentByRoot(jarId, f, t))[b.categoryId] ?? 0;
      carry += b.amountMinor - s;
      m = DateTime(m.year, m.month + 1, 1);
    }
    return carry;
  }

  final exp = <BudgetLine>[], inc = <BudgetLine>[];
  for (final c in cats.values) {
    final b = items[c.id];
    final valid = b != null && b.validFrom.compareTo(to) <= 0;
    final sp = spent[c.id] ?? 0;
    if (!valid && sp == 0) continue;
    final limit = valid ? (b.amountMinor * kind.factor).round() : 0;
    final line = BudgetLine(c, limit, sp, valid ? await carryFor(b) : 0);
    (c.kind == 'income' ? inc : exp).add(line);
  }
  // Inversión como gasto (ajuste de la hucha): línea sin límite con lo aportado.
  final inv = spent[Repository.investmentCategoryId] ?? 0;
  if (inv != 0) exp.add(BudgetLine(Repository.investmentCategory(jarId, investmentName), 0, inv, 0));
  // Primero las que tienen límite; luego por gasto.
  int order(BudgetLine a, BudgetLine b) =>
      a.hasBudget != b.hasBudget ? (a.hasBudget ? -1 : 1) : b.spent.compareTo(a.spent);
  exp.sort(order);
  inc.sort(order);
  return BudgetMonth(p.from, exp, inc, p);
}

/// Gasto, presupuesto e ingresos de los últimos [n] periodos del mismo tipo, terminando en [p].
Future<List<(Period, int spent, int budget, int received)>> budgetHistoryFor(Repository repo, String jarId, BudgetKind kind, Period p,
    {int? n}) async {
  final count = n ?? kind.history;
  final out = <(Period, int, int, int)>[];
  for (var i = count - 1; i >= 0; i--) {
    final q = i == 0 ? p : kind.periodOf(_back(kind, p.from, i));
    final b = await computeBudgetFor(repo, jarId, kind, q);
    out.add((q, b.spent, b.budget, b.received));
  }
  return out;
}

DateTime _back(BudgetKind kind, DateTime from, int i) => switch (kind) {
      BudgetKind.week => addDays(from, -7 * i),
      BudgetKind.month => DateTime(from.year, from.month - i, 1),
      BudgetKind.quarter => DateTime(from.year, from.month - 3 * i, 1),
      BudgetKind.half => DateTime(from.year, from.month - 6 * i, 1),
      BudgetKind.year => DateTime(from.year - i, 1, 1),
    };

/// Periodo siguiente (n = 1) o anterior (n = −1) del mismo tipo.
Period shiftBudgetPeriod(BudgetKind kind, Period p, int n) => kind.periodOf(_back(kind, p.from, -n));
