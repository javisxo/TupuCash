import 'dart:math' as math;

import 'package:drift/drift.dart';

import '../core/ids.dart';
import 'db.dart';
import 'repository.dart';

/// Una cuota del cuadro de amortización (sistema francés: cuota fija).
class LoanInstallment {
  final int n; // 1, 2, 3…
  final DateTime date;
  final int payment, interest, principal, pendingAfter;
  const LoanInstallment(this.n, this.date, this.payment, this.interest, this.principal, this.pendingAfter);
}

/// Cuota fija mensual de [principalMinor] al [ratePct] % TIN anual en [months] meses.
int loanPayment(int principalMinor, double ratePct, int months) {
  if (months <= 0) return principalMinor;
  final r = ratePct / 100 / 12;
  if (r == 0) return (principalMinor / months).ceil();
  return (principalMinor * r / (1 - math.pow(1 + r, -months))).round();
}

/// Cuadro de amortización completo. La última cuota ajusta los redondeos para que lo pendiente quede a cero.
List<LoanInstallment> amortization(int principalMinor, double ratePct, int months, DateTime first) {
  final r = ratePct / 100 / 12;
  final pay = loanPayment(principalMinor, ratePct, months);
  var pending = principalMinor;
  final out = <LoanInstallment>[];
  for (var k = 1; k <= months && pending > 0; k++) {
    final interest = (pending * r).round();
    var principal = pay - interest;
    if (k == months || principal > pending) principal = pending;
    pending -= principal;
    out.add(LoanInstallment(k, DateTime(first.year, first.month + k - 1, first.day), principal + interest, interest, principal, pending));
  }
  return out;
}

/// Préstamos con interés (hipoteca, préstamo personal) sobre una cuenta de pasivo. Cada cuota son dos movimientos
/// programados: la parte de capital (transferencia desde la cuenta de pago, baja la deuda) y los intereses (gasto).
/// Se mantienen programadas las próximas 24 cuotas; las que vencen se apuntan solas si el préstamo lo tiene así.
class LoansRepo {
  final Repository repo;
  LoansRepo(this.repo);
  AppDatabase get db => repo.db;

  static const window = 24;

  Future<Loan?> loanOf(String accountId) =>
      (db.select(db.loans)..where((l) => l.accountId.equals(accountId) & l.deletedAt.isNull())).getSingleOrNull();

  /// Crea (o sustituye) el préstamo de [accountId]: lo pendiente hoy, el TIN, las cuotas que quedan y la fecha de la
  /// próxima. El saldo del pasivo se pone en −pendiente (con un ajuste si ya tenía otro).
  Future<String> save({
    required String accountId,
    required String payFromAccountId,
    required int pendingMinor,
    required double ratePct,
    required int months,
    required String firstDate,
    required String interestCategoryId,
    bool autoPost = true,
  }) async {
    final acc = await (db.select(db.accounts)..where((a) => a.id.equals(accountId))).getSingle();
    final old = await loanOf(accountId);
    if (old != null) await remove(old.id, keepPast: true);
    final id = newId();
    final now = nowMs();
    await db.into(db.loans).insert(LoansCompanion.insert(
        id: id, createdAt: now, updatedAt: now, jarId: acc.jarId, accountId: accountId, payFromAccountId: payFromAccountId,
        principalMinor: pendingMinor, rate: ratePct.toString(), months: months, startDate: firstDate,
        interestCategoryId: Value(interestCategoryId), autoPost: Value(autoPost)));
    final balance = (await repo.watchAccounts(acc.jarId).first).firstWhere((b) => b.account.id == accountId).balanceMinor;
    if (balance != -pendingMinor) {
      await repo.adjustBalance(jarId: acc.jarId, accountId: accountId, targetMinor: -pendingMinor, currentMinor: balance, currency: acc.currency);
    }
    await sync();
    return id;
  }

  /// Categoría de gasto para los intereses (se crea la primera vez).
  Future<String> interestCategory(String jarId, String name) async {
    final found = await (db.select(db.categories)
          ..where((c) => c.jarId.equals(jarId) & c.kind.equals('expense') & c.name.equals(name) & c.deletedAt.isNull()))
        .get();
    return found.firstOrNull?.id ?? await repo.createCategory(jarId: jarId, kind: 'expense', name: name, icon: 'loan', color: 0);
  }

  List<LoanInstallment> table(Loan l) => amortization(l.principalMinor, double.tryParse(l.rate) ?? 0, l.months, parseDateKey(l.startDate));

  /// Asegura las próximas cuotas programadas de cada préstamo y apunta las vencidas (si es automático).
  Future<void> sync({DateTime? now}) async {
    final today = dateKey(now ?? DateTime.now());
    final horizon = dateKey(DateTime((now ?? DateTime.now()).year, (now ?? DateTime.now()).month + window, 28));
    for (final l in await (db.select(db.loans)..where((l) => l.deletedAt.isNull())).get()) {
      final acc = await (db.select(db.accounts)..where((a) => a.id.equals(l.accountId))).getSingleOrNull();
      final from = await (db.select(db.accounts)..where((a) => a.id.equals(l.payFromAccountId))).getSingleOrNull();
      if (acc == null || from == null) continue;
      for (final c in table(l)) {
        final d = dateKey(c.date);
        if (d.compareTo(horizon) > 0) break;
        final capId = deterministicId('loan-cap', '${l.id}:${c.n}');
        final intId = deterministicId('loan-int', '${l.id}:${c.n}');
        final exists = await (db.select(db.txns)..where((t) => t.id.equals(capId))).getSingleOrNull();
        if (exists == null) {
          final now0 = nowMs();
          final status = l.autoPost && d.compareTo(today) <= 0 ? 'paid' : 'planned';
          await db.transaction(() async {
            await db.into(db.txns).insert(TxnsCompanion.insert(
                id: capId, createdAt: now0, updatedAt: now0, jarId: l.jarId, date: d, kind: 'transfer', status: Value(status),
                note: Value('${acc.name} · ${c.n}/${l.months}')));
            await db.into(db.txnLines).insert(TxnLinesCompanion.insert(
                id: deterministicId(capId, 'l0'), createdAt: now0, updatedAt: now0, jarId: l.jarId, transactionId: capId, accountId: Value(from.id),
                amountMinor: -c.principal, currency: Value(from.currency), baseMinor: -c.principal));
            await db.into(db.txnLines).insert(TxnLinesCompanion.insert(
                id: deterministicId(capId, 'l1'), createdAt: now0, updatedAt: now0, jarId: l.jarId, transactionId: capId, accountId: Value(acc.id),
                amountMinor: c.principal, currency: Value(acc.currency), baseMinor: c.principal, sort: const Value(1)));
            if (c.interest > 0) {
              await db.into(db.txns).insert(TxnsCompanion.insert(
                  id: intId, createdAt: now0, updatedAt: now0, jarId: l.jarId, date: d, kind: 'expense', status: Value(status),
                  note: Value('${acc.name} · ${c.n}/${l.months}')));
              await db.into(db.txnLines).insert(TxnLinesCompanion.insert(
                  id: deterministicId(intId, 'l0'), createdAt: now0, updatedAt: now0, jarId: l.jarId, transactionId: intId, accountId: Value(from.id),
                  amountMinor: -c.interest, currency: Value(from.currency), baseMinor: -c.interest));
              await db.into(db.txnLines).insert(TxnLinesCompanion.insert(
                  id: deterministicId(intId, 'l1'), createdAt: now0, updatedAt: now0, jarId: l.jarId, transactionId: intId, categoryId: Value(l.interestCategoryId),
                  amountMinor: c.interest, currency: Value(from.currency), baseMinor: c.interest, sort: const Value(1)));
            }
          });
        } else if (l.autoPost && exists.status == 'planned' && d.compareTo(today) <= 0) {
          await repo.markPaid(capId);
          await repo.markPaid(intId);
        }
      }
    }
  }

  /// Quita el préstamo y sus cuotas pendientes (las ya pagadas se quedan si [keepPast]).
  Future<void> remove(String loanId, {bool keepPast = true}) async {
    final l = await (db.select(db.loans)..where((x) => x.id.equals(loanId))).getSingle();
    for (final c in table(l)) {
      for (final id in [deterministicId('loan-cap', '${l.id}:${c.n}'), deterministicId('loan-int', '${l.id}:${c.n}')]) {
        final t = await (db.select(db.txns)..where((t) => t.id.equals(id) & t.deletedAt.isNull())).getSingleOrNull();
        if (t != null && (!keepPast || t.status == 'planned')) await repo.deleteTxn(id);
      }
    }
    await (db.update(db.loans)..where((x) => x.id.equals(loanId))).write(LoansCompanion(deletedAt: Value(nowMs()), updatedAt: Value(nowMs())));
  }
}
