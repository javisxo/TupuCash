import 'package:drift/drift.dart';

import '../core/ids.dart';
import '../core/money.dart';
import '../data/db.dart';
import '../data/repository.dart';
import 'money_pro.dart';

class ImportOptions {
  /// No crear las categorías que ningún movimiento usa.
  final bool skipUnusedCategories;
  final String jarName;
  final String locale;
  const ImportOptions({required this.jarName, required this.locale, this.skipUnusedCategories = true});
}

class BalanceMismatch {
  final String account;
  final int expectedMinor;
  final int actualMinor;
  final String currency;
  const BalanceMismatch(this.account, this.expectedMinor, this.actualMinor, this.currency);
}

class ImportResult {
  final String jarId;
  final int accounts;
  final int categories;
  final int transactions;
  final List<BalanceMismatch> mismatches;
  final int schedules;
  const ImportResult(this.jarId, this.accounts, this.categories, this.transactions, this.mismatches, [this.schedules = 0]);
}

/// Importa una copia de Money Pro en una hucha nueva (mapeo en DATA_MODEL.md §8).
class MoneyProImporter {
  final Repository repo;
  MoneyProImporter(this.repo);

  AppDatabase get db => repo.db;

  Future<ImportResult> run(MoneyProBackup b, ImportOptions o) async {
    final base = b.baseCurrency;
    final jarId = await repo.createJar(o.jarName, locale: o.locale, currency: base, seed: false);
    await repo.ensureSections(jarId, o.locale);
    final usedCurrencies = b.accounts.map((a) => a.currency).toSet()..remove(base);
    await repo.setRates(jarId, {for (final c in usedCurrencies) if (b.rates[c] != null) c: b.rates[c]!});
    final now = nowMs();
    final system = {
      for (final c in await (db.select(db.categories)..where((c) => c.jarId.equals(jarId) & c.systemKey.isNotNull())).get())
        c.systemKey!: c.id,
    };

    // Cuentas
    final accIds = <String, String>{};
    final accCur = <String, String>{};
    final accGroup = <String, String>{};
    var order = 0;
    for (final a in b.accounts) {
      final id = newId();
      accIds[a.id] = id;
      accCur[a.id] = a.currency;
      accGroup[a.id] = a.group;
      await db.into(db.accounts).insert(AccountsCompanion.insert(
            id: id, createdAt: now, updatedAt: now, jarId: jarId, name: a.name, group: Value(a.group),
            currency: Value(a.currency), hidden: Value(a.hidden), sortOrder: Value(order++), description: Value(a.description),
            icon: Value(switch (a.group) {
              'investment' => 'chart',
              'crypto' => 'coin',
              'asset' => 'home',
              'credit_card' => 'card',
              'liability' => 'receipt',
              _ => _accountIcon(a.name),
            }),
          ));
    }

    // Categorías (padres primero)
    final used = b.usedCategoryIds;
    final cats = b.categories.where((c) => !o.skipUnusedCategories || used.contains(c.id)).toList();
    final catIds = <String, String>{};
    final parents = cats.where((c) => c.parentId == null).toList();
    final colorOf = <String, int>{};
    for (var i = 0; i < parents.length; i++) {
      final c = parents[i];
      final id = newId();
      catIds[c.id] = id;
      colorOf[c.id] = i % 6;
      await db.into(db.categories).insert(CategoriesCompanion.insert(
            id: id, createdAt: now, updatedAt: now, jarId: jarId, kind: c.kind, name: c.name,
            icon: Value(guessIcon(c.name, c.kind)), color: Value(colorOf[c.id]!), sortOrder: Value(i),
            archivedAt: Value(c.hidden ? now : null), defaultAccountId: Value(accIds[c.defaultAccountId]),
          ));
    }
    var j = 0;
    for (final c in cats.where((c) => c.parentId != null)) {
      final parentId = catIds[c.parentId];
      if (parentId == null) continue; // padre borrado en Money Pro
      final id = newId();
      catIds[c.id] = id;
      final parentName = b.categories.firstWhere((x) => x.id == c.parentId).name;
      await db.into(db.categories).insert(CategoriesCompanion.insert(
            id: id, createdAt: now, updatedAt: now, jarId: jarId, kind: c.kind, name: c.name, parentId: Value(parentId),
            icon: Value(guessIcon(c.name, c.kind, fallback: guessIcon(parentName, c.kind))),
            color: Value(colorOf[c.parentId] ?? 6), sortOrder: Value(j++),
            archivedAt: Value(c.hidden ? now : null), defaultAccountId: Value(accIds[c.defaultAccountId]),
          ));
    }

    // Movimientos
    int minor(double v, String cur) => Money.fromDecimal(v, cur);
    int toBase(double v, String cur) => Money.fromDecimal(cur == base ? v : v / (b.rates[cur] ?? 1), base);
    var imported = 0;
    await db.batch((batch) {
      for (final t in b.transactions) {
        if (t.isPlan) continue; // plantilla de programado: no es un movimiento (sí se usa para el programado)
        final acc = accIds[t.accountId];
        if (acc == null) continue;
        final cur = accCur[t.accountId]!;
        final txnId = newId();
        final lines = <TxnLinesCompanion>[];
        String kind;
        void line({String? account, String? category, required int amount, required String currency, required int baseAmount}) {
          lines.add(TxnLinesCompanion.insert(
            id: newId(), createdAt: now, updatedAt: now, jarId: jarId, transactionId: txnId,
            accountId: Value(account), categoryId: Value(category), amountMinor: amount, currency: Value(currency),
            baseMinor: baseAmount, cleared: Value(account != null && t.cleared), sort: Value(lines.length),
          ));
        }

        switch (t.type) {
          case 0 || 1:
            // Gasto/ingreso: categorías del reparto; si no suma el total, la diferencia va a la primera.
            kind = t.type == 0 ? 'expense' : 'income';
            final sign = t.type == 0 ? 1 : -1; // signo de las líneas de categoría
            final splits = t.splits.where((s) => catIds[s.$1] != null).toList();
            if (splits.isEmpty) continue;
            final bases = [for (final s in splits) toBase(s.$2, cur)];
            final totalBase = toBase(t.sum, cur);
            bases[0] += totalBase - bases.fold(0, (a, x) => a + x);
            line(account: acc, amount: -sign * minor(t.sum, cur), currency: cur, baseAmount: -sign * totalBase);
            for (var i = 0; i < splits.length; i++) {
              line(category: catIds[splits[i].$1], amount: sign * bases[i], currency: base, baseAmount: sign * bases[i]);
            }
          case 2 || 3:
            final toKey = t.type == 2 ? t.secondAccountId : t.assetAccountId;
            final to = accIds[toKey];
            if (to == null) continue;
            kind = 'transfer';
            final toCur = accCur[toKey]!;
            final toAmount = t.type == 2 && t.secondSum != 0 ? t.secondSum : t.sum;
            final b0 = toBase(t.sum, cur);
            line(account: acc, amount: -minor(t.sum, cur), currency: cur, baseAmount: -b0);
            line(account: to, amount: minor(toAmount, toCur), currency: toCur, baseAmount: b0);
          case 7 || 8:
            if (t.sum == 0) continue;
            kind = t.type == 7 ? 'opening' : 'adjustment';
            final cat = system[t.type == 7 ? 'opening' : 'adjustment']!;
            final b0 = toBase(t.sum, cur);
            line(account: acc, amount: minor(t.sum, cur), currency: cur, baseAmount: b0);
            line(category: cat, amount: -b0, currency: base, baseAmount: -b0);
          default:
            continue;
        }
        batch.insert(db.txns, TxnsCompanion.insert(
          id: txnId, createdAt: now, updatedAt: now, jarId: jarId, date: dateKey(t.date), kind: kind,
          note: Value(t.note), reference: Value(t.reference),
          importSource: const Value('moneypro'), importRef: Value(t.id),
        ));
        batch.insertAll(db.txnLines, lines);
        imported++;
      }
    });

    // Programados activos: siguen desde la última ocurrencia que ya generó Money Pro.
    var schedules = 0;
    for (final sc in b.schedules) {
      final t = sc.parent;
      final acc = accIds[t.accountId];
      if (acc == null) continue;
      final cur = accCur[t.accountId]!;
      final toKey = t.type == 2 ? t.secondAccountId : (t.type == 3 ? t.assetAccountId : null);
      if ((t.type == 2 || t.type == 3) && accIds[toKey] == null) continue;
      final cat = t.splits.isEmpty ? null : catIds[t.splits.first.$1];
      if ((t.type == 0 || t.type == 1) && cat == null) continue;
      if (!{0, 1, 2, 3}.contains(t.type)) continue;
      await repo.createSchedule(
        jarId: jarId,
        kind: switch (t.type) { 0 => 'expense', 1 => 'income', _ => 'transfer' },
        accountId: acc,
        toAccountId: toKey == null ? null : accIds[toKey],
        categoryId: (t.type == 0 || t.type == 1) ? cat : null,
        amountMinor: minor(t.sum, cur),
        toAmountMinor: t.type == 2 && t.secondSum != 0 ? minor(t.secondSum, accCur[toKey]!) : null,
        note: t.note,
        freq: sc.freq,
        interval: sc.interval,
        startDate: dateKey(t.date),
        endDate: sc.end == null ? null : dateKey(sc.end!),
        autoPost: true,
        lastGenerated: dateKey(sc.lastGenerated),
      );
      schedules++;
    }

    // Verificación: saldo calculado vs el que tenía Money Pro.
    final balances = {for (final x in await repo.watchAccounts(jarId).first) x.account.id: x.balanceMinor};
    final mismatches = <BalanceMismatch>[];
    for (final a in b.accounts) {
      final expected = minor(a.storedBalance, a.currency);
      final actual = balances[accIds[a.id]] ?? 0;
      if ((expected - actual).abs() > 1) mismatches.add(BalanceMismatch(a.name, expected, actual, a.currency));
    }
    return ImportResult(jarId, accIds.length, catIds.length, imported, mismatches, schedules);
  }
}

String _accountIcon(String name) {
  final n = name.toLowerCase();
  if (n.contains('efectivo') || n.contains('cash')) return 'cash';
  if (n.contains('usdc') || n.contains('btc') || n.contains('cripto') || n.contains('crypto')) return 'coin';
  return 'bank';
}

/// Icono aproximado a partir del nombre (Money Pro usa iconos propios que no se pueden reutilizar).
String guessIcon(String name, String kind, {String? fallback}) {
  final n = name.toLowerCase();
  const rules = <(List<String>, String)>[
    (['ni puta idea', 'no sé', 'nose'], 'help'),
    (['tonter', 'caprich'], 'smile'),
    (['correcci', 'ajuste'], 'tune'),
    (['super', 'mercad', 'grocer', 'aliment'], 'cart'),
    (['comida fuera', 'restaur', 'cena', 'dinner'], 'restaurant'),
    (['café', 'cafe', 'coffee'], 'coffee'),
    (['domicilio', 'delivery', 'glovo'], 'delivery'),
    (['combust', 'gasol', 'fuel', 'diesel'], 'fuel'),
    (['aparca', 'parking'], 'parking'),
    (['peaje', 'toll'], 'toll'),
    (['taxi', 'uber', 'cabify'], 'taxi'),
    (['itv', 'inspec'], 'inspection'),
    (['multa', 'fine'], 'fine'),
    (['lavado', 'autolav', 'car wash'], 'water'),
    (['herramient', 'tool'], 'build'),
    (['reparac', 'repair'], 'handyman'),
    (['seguro', 'insur'], 'insurance'),
    (['moto'], 'moto'),
    (['autom', 'vehícul', 'vehicul', 'coche', 'car'], 'car'),
    (['transporte', 'transport', 'bus', 'metro', 'tren'], 'bus'),
    (['alquiler', 'hipoteca', 'rent', 'mortgage'], 'key'),
    (['luz', 'electric'], 'bolt'),
    (['agua', 'water'], 'water'),
    (['gas'], 'flame'),
    (['internet', 'wifi', 'fibra'], 'wifi'),
    (['teléfono', 'telefono', 'móvil', 'movil', 'phone'], 'phone'),
    (['server', 'homelab'], 'storage'),
    (['teclado', 'keyboard'], 'keyboard'),
    (['audio', 'auricular', 'headphone'], 'headphones'),
    (['set-up', 'setup', 'tecnolog', 'tech'], 'devices'),
    (['mobiliario', 'mueble'], 'chair'),
    (['casa', 'hogar', 'home'], 'home'),
    (['farmac', 'pharm'], 'pharmacy'),
    (['fisio', 'physio'], 'healing'),
    (['médico', 'medico', 'doctor', 'dentist'], 'doctor'),
    (['jiu', 'judo', 'karate', 'bjj', 'martial', 'marcial'], 'martial'),
    (['personal training', 'entrenador'], 'gym'),
    (['gym', 'gimnas', 'ejercicio', 'training', 'deporte', 'sport', 'competic'], 'gym'),
    (['dieta', 'diet', 'nutric'], 'restaurant'),
    (['peluq', 'barber', 'haircut'], 'haircut'),
    (['perfume'], 'face'),
    (['aseo', 'higiene'], 'sanitizer'),
    (['lentilla', 'óptica', 'optica'], 'face'),
    (['personal'], 'heart'),
    (['salud', 'health'], 'heart'),
    (['fiesta', 'party', 'salida'], 'party'),
    (['cine', 'movie', 'teatro'], 'movie'),
    (['viaje', 'travel', 'vuelo'], 'flight'),
    (['game', 'juego', 'videojuego'], 'game'),
    (['ocio', 'leisure'], 'ticket'),
    (['suscrip', 'subscri', 'netflix', 'disney', 'spotify', 'claude', 'money pro'], 'subscription'),
    (['ropa', 'cloth'], 'clothes'),
    (['libro', 'book'], 'books'),
    (['curso', 'formación', 'formacion', 'educa', 'school'], 'school'),
    (['mascot', 'pet', 'veterin'], 'paw'),
    (['regalo', 'gift'], 'gift'),
    (['impuesto', 'tax'], 'tax'),
    (['comisi', 'fee'], 'percent'),
    (['deuda', 'préstamo', 'prestamo', 'tarjeta', 'loan', 'debt'], 'handshake'),
    (['inversi', 'invest', 'fondo'], 'chart'),
    (['pensión', 'pension'], 'savings'),
    (['salario', 'nómina', 'nomina', 'salary'], 'briefcase'),
    (['pago por grupo', 'bizum'], 'handshake'),
    (['interes', 'interés', 'remunera'], 'savings'),
    (['dividend'], 'dividend'),
    (['cripto', 'crypto', 'btc', 'bitcoin', 'usdc', 'bit2me', 'bat'], 'bitcoin'),
    (['venta', 'sale'], 'tag'),
    (['devoluc', 'refund', 'reembolso'], 'undo'),
    (['varios', 'otros', 'otro', 'other'], 'dots'),
    (['comida', 'food'], 'food'),
  ];
  for (final (keys, icon) in rules) {
    if (keys.any(n.contains)) return icon;
  }
  return fallback ?? (kind == 'income' ? 'trend' : 'dots');
}

/// Lo que se arreglaría en una hucha importada de Money Pro antes de la 0.8.3: los movimientos que en realidad eran
/// plantillas de programados y, si el usuario pulsó «Ajustar a los saldos de Money Pro», el ajuste que los compensaba.
class MoneyProRepair {
  final List<String> txnIds; // plantillas importadas como movimientos
  final List<String> adjustmentIds; // ajustes que solo compensaban esas plantillas
  final Map<String, int> byAccount; // nombre de cuenta → lo que se quita (en su moneda)
  /// Cuentas cuyo saldo inicial se tocó con «Ajustar a los saldos de Money Pro» para compensar: id → lo que se devuelve.
  final Map<String, int> openingFix;

  /// Categorías sin cuenta por defecto a las que Money Pro sí les ponía una: id categoría → id cuenta.
  final Map<String, String> categoryAccounts;
  const MoneyProRepair(this.txnIds, this.adjustmentIds, this.byAccount, [this.openingFix = const {}, this.categoryAccounts = const {}]);
  bool get isEmpty => txnIds.isEmpty && categoryAccounts.isEmpty;
}

class MoneyProRepairer {
  final Repository repo;
  MoneyProRepairer(this.repo);
  AppDatabase get db => repo.db;

  /// Busca en [jarId] lo que hay que arreglar de una importación anterior de [b]: movimientos importados desde
  /// plantillas (antes de la 0.8.3) y cuentas por defecto de las categorías (antes de la 0.8.5).
  Future<MoneyProRepair> plan(String jarId, MoneyProBackup b) async {
    final cats = await _categoryAccounts(jarId, b);
    final plans = {for (final t in b.transactions) if (t.isPlan) t.id};
    if (plans.isEmpty) return MoneyProRepair(const [], const [], const {}, const {}, cats);
    final txns = await (db.select(db.txns)
          ..where((t) => t.jarId.equals(jarId) & t.deletedAt.isNull() & t.importSource.equals('moneypro') & t.importRef.isIn(plans)))
        .get();
    if (txns.isEmpty) return MoneyProRepair(const [], const [], const {}, const {}, cats);
    final ids = txns.map((t) => t.id).toList();
    final lines = await (db.select(db.txnLines)..where((l) => l.transactionId.isIn(ids) & l.accountId.isNotNull() & l.deletedAt.isNull())).get();
    final perAccount = <String, int>{};
    for (final l in lines) {
      perAccount[l.accountId!] = (perAccount[l.accountId!] ?? 0) + l.amountMinor;
    }
    // Lo que lo compensaba: el saldo inicial corregido con el botón «Ajustar a los saldos de Money Pro» (el inicial ya
    // no coincide con el de la copia justo en lo que sumaban las plantillas) o un ajuste por el importe contrario.
    final adjustments = <String>[];
    final openingFix = <String, int>{};
    final accByMpId = <String, String>{}; // id Money Pro → id TupuCash, por el nombre
    final jarAccounts = await (db.select(db.accounts)..where((a) => a.jarId.equals(jarId) & a.deletedAt.isNull())).get();
    for (final a in b.accounts) {
      final m = jarAccounts.where((x) => x.name == a.name).firstOrNull;
      if (m != null) accByMpId[a.id] = m.id;
    }
    for (final e in perAccount.entries) {
      if (e.value == 0) continue;
      final mpId = accByMpId.entries.where((x) => x.value == e.key).firstOrNull?.key;
      final acc = jarAccounts.firstWhere((a) => a.id == e.key);
      final backupOpening = b.transactions
          .where((t) => !t.isPlan && t.type == 7 && t.accountId == mpId)
          .fold(0, (s, t) => s + Money.fromDecimal(t.sum, acc.currency));
      final current = (await db.customSelect(
        '''
        SELECT COALESCE(SUM(l.amount_minor), 0) AS v FROM transaction_lines l JOIN transactions t ON t.id = l.transaction_id
        WHERE l.account_id = ? AND t.kind = 'opening' AND t.deleted_at IS NULL AND l.deleted_at IS NULL
        ''',
        variables: [Variable.withString(e.key)],
      ).getSingle()).read<int>('v');
      if (mpId != null && current - backupOpening == -e.value) {
        openingFix[e.key] = e.value;
        continue;
      }
      final rows = await db.customSelect(
        '''
        SELECT t.id AS id FROM transactions t JOIN transaction_lines l ON l.transaction_id = t.id
        WHERE t.jar_id = ? AND t.kind = 'adjustment' AND t.deleted_at IS NULL AND t.import_source IS NULL
          AND l.account_id = ? AND l.amount_minor = ? AND l.deleted_at IS NULL
        ORDER BY t.created_at LIMIT 1
        ''',
        variables: [Variable.withString(jarId), Variable.withString(e.key), Variable.withInt(-e.value)],
      ).getSingleOrNull();
      if (rows != null) adjustments.add(rows.read<String>('id'));
    }
    final accounts = {for (final a in await (db.select(db.accounts)..where((a) => a.jarId.equals(jarId))).get()) a.id: a.name};
    return MoneyProRepair(ids, adjustments, {for (final e in perAccount.entries) if (e.value != 0) accounts[e.key] ?? e.key: e.value}, openingFix, cats);
  }

  /// Cuentas por defecto de Money Pro para las categorías de la hucha que aún no tienen (por nombre de la categoría,
  /// de su padre y de la cuenta). Las que ya tienen una elegida no se tocan.
  Future<Map<String, String>> _categoryAccounts(String jarId, MoneyProBackup b) async {
    final mpAccName = {for (final a in b.accounts) a.id: a.name};
    final mpCatById = {for (final c in b.categories) c.id: c};
    final accounts = await (db.select(db.accounts)..where((a) => a.jarId.equals(jarId) & a.deletedAt.isNull())).get();
    final cats = await (db.select(db.categories)..where((c) => c.jarId.equals(jarId) & c.deletedAt.isNull())).get();
    final catById = {for (final c in cats) c.id: c};
    String key(String kind, String name, String? parentName) => '$kind|${parentName ?? ''}|$name';
    final mine = {
      for (final c in cats) key(c.kind, c.name, c.parentId == null ? null : catById[c.parentId]?.name): c,
    };
    final out = <String, String>{};
    for (final c in b.categories) {
      if (c.defaultAccountId == null) continue;
      final accName = mpAccName[c.defaultAccountId];
      final acc = accounts.where((a) => a.name == accName).firstOrNull;
      final cat = mine[key(c.kind, c.name, c.parentId == null ? null : mpCatById[c.parentId]?.name)];
      if (acc == null || cat == null || cat.defaultAccountId != null) continue;
      out[cat.id] = acc.id;
    }
    return out;
  }

  /// Borra (a la papelera) las plantillas y los ajustes que las compensaban, y pone las cuentas por defecto.
  Future<void> apply(MoneyProRepair r) async {
    for (final e in r.categoryAccounts.entries) {
      await repo.setCategoryAccount(e.key, e.value);
    }
    for (final id in [...r.txnIds, ...r.adjustmentIds]) {
      await repo.deleteTxn(id);
    }
    for (final e in r.openingFix.entries) {
      final acc = await (db.select(db.accounts)..where((a) => a.id.equals(e.key))).getSingle();
      await repo.adjustOpening(jarId: acc.jarId, accountId: acc.id, diff: e.value, currency: acc.currency);
    }
  }
}
