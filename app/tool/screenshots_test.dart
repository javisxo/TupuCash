// Genera las capturas de la interfaz con datos de demostración para el README.
// Uso: flutter test tool/screenshots_test.dart   → docs/screenshots/*.png
// (no forma parte de la batería de tests normal). Los datos son inventados y relativos a la fecha de hoy.
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tupucash/core/ids.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/debts.dart';
import 'package:tupucash/data/investments.dart';
import 'package:tupucash/data/price_source.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/main.dart';
import 'package:tupucash/l10n/strings.dart';
import 'package:tupucash/state/providers.dart';
import 'package:tupucash/ui/reports.dart';

const outDir = '../docs/screenshots';
const shotKey = ValueKey('shot');

void main() {
  setUpAll(() async {
    final jakarta = FontLoader('PlusJakartaSans')..addFont(rootBundle.load('assets/fonts/PlusJakartaSans.ttf'));
    await jakarta.load();
    // Los tests no cargan la fuente de iconos: sin esto saldrían cuadrados.
    final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    final symbols = FontLoader('packages/material_symbols_icons/MaterialSymbolsRounded')
      ..addFont(rootBundle.load('packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf'));
    await symbols.load();
  });

  late AppDatabase db;
  late Repository repo;
  late String jarId;

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 20));
  }

  Future<void> shot(WidgetTester tester, String name, {bool wait = true}) async {
    if (wait) await settle(tester);
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(shotKey));
    await tester.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 2);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      // Las que empiezan por «x-» son de comprobación: van a CHECK_DIR (si está) y no al README.
      final dir = name.startsWith('x-') ? (Platform.environment['CHECK_DIR'] ?? '$outDir/check') : outDir;
      File('$dir/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  /// (Re)arranca la app desde Hoy.
  Future<void> launch(WidgetTester tester, {String accent = 'green', String theme = 'dark'}) async {
    await tester.pumpWidget(RepaintBoundary(
      key: shotKey,
      child: ProviderScope(
        key: UniqueKey(),
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          investmentsProvider.overrideWithValue(Investments(repo, source: _DemoPrices())), // sin internet en las capturas
          initialSettingsProvider.overrideWithValue(AppSettings(accent: accent, theme: theme, locale: 'es', jarId: jarId)),
        ],
        child: const TupuCashApp(),
      ),
    ));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    if (f.evaluate().isEmpty) {
      // Fuera de pantalla en una lista larga (Más): se desplaza hasta verlo.
      try {
        await tester.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).last, maxScrolls: 30);
      } catch (_) {
        await tester.scrollUntilVisible(f, -300, scrollable: find.byType(Scrollable).last, maxScrolls: 30);
      }
    }
    await tester.ensureVisible(f);
    await settle(tester);
    await tester.tap(f);
    await settle(tester);
  }

  testWidgets('capturas con datos de demostración', (tester) async {
    await tester.runAsync(() async {
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      repo = Repository(db);
      jarId = await repo.ensureDefaultJar('es');
      await _demoData(db, repo, jarId);
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    await launch(tester);
    await shot(tester, '01-hoy');

    await tap(tester, find.bySemanticsLabel(RegExp('^Abrir calendario')));
    await shot(tester, '02-calendario');

    await launch(tester);
    await tap(tester, find.byTooltip('Apuntar movimiento'));
    await shot(tester, '03-apuntar');
    await tap(tester, find.text('Comida').last);
    await shot(tester, '04-subcategorias');
    await tap(tester, find.text('Restaurantes'));
    for (final k in ['3', '2', ',', '5']) {
      await tester.tap(find.text(k).last);
      await tester.pump();
    }
    await shot(tester, '05-importe');

    await launch(tester);
    await tap(tester, find.text('Saldo').last);
    await shot(tester, '06-saldo');
    await tap(tester, find.text('Cuenta Ahorro'));
    await shot(tester, '07-cuenta-remunerada');
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    await tap(tester, find.text('Fondo indexado'));
    await shot(tester, '13-fondo');

    await launch(tester);
    await tap(tester, find.text('Presupuesto').last);
    await tap(tester, find.byTooltip('Mes anterior')); // el mes pasado, ya completo
    await shot(tester, '08-presupuesto');

    await tap(tester, find.text('Informes').last);
    await shot(tester, '09-informes');
    await tap(tester, find.text('Ingresos/gastos'));
    await tap(tester, find.byTooltip('Mes anterior'));
    await shot(tester, '10-ingresos-gastos');
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    await tap(tester, find.text('Activo neto'));
    await shot(tester, '11-activo-neto');

    await launch(tester);
    await tap(tester, find.text('Más').last);
    await shot(tester, '12-mas');
    await tap(tester, find.text('Importar'));
    await shot(tester, '14-importar');
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    await tap(tester, find.text('Deudas'));
    await shot(tester, '15-deudas');
    await tap(tester, find.text('Lucía'));
    await shot(tester, 'x-deuda-persona');
    await tap(tester, find.text('Me devuelve'));
    await shot(tester, 'x-deuda-devolver');
    await launch(tester);
    await tap(tester, find.text('Más').last);
    await tap(tester, find.text('Copias'));
    await shot(tester, 'x-copia');
    await launch(tester);
    await tap(tester, find.text('Saldo').last);
    await tester.scrollUntilVisible(find.text('DEUDAS'), 300, scrollable: find.byType(Scrollable).first);
    await settle(tester);
    await shot(tester, 'x-saldo-deudas');

    // ── Comprobaciones visuales (no van al README) ──
    await launch(tester);
    await tap(tester, find.text('Saldo').last);
    await tester.scrollUntilVisible(find.text('Bitcoin'), 300, scrollable: find.byType(Scrollable).first);
    await tap(tester, find.text('Bitcoin'));
    await tester.scrollUntilVisible(find.text('Seguir por participaciones'), 300,
        scrollable: find.descendant(of: find.byType(Scaffold).last, matching: find.byType(Scrollable)).first);
    await tester.ensureVisible(find.text('Seguir por participaciones'));
    await settle(tester);
    await tap(tester, find.text('Seguir por participaciones'));
    await tap(tester, find.text('Un solo fondo'));
    await tester.enterText(find.byType(TextField).first, 'btc');
    await tap(tester, find.text('Buscar'));
    await shot(tester, 'x-fondo-resultados');
    await tap(tester, find.text('Bitcoin (BTC)'));
    await shot(tester, 'x-fondo-elegido');

    await launch(tester);
    await tap(tester, find.text('Saldo').last);
    await tester.scrollUntilVisible(find.text('Nueva cuenta'), 300, scrollable: find.byType(Scrollable).first);
    await tap(tester, find.text('Nueva cuenta'));
    await shot(tester, 'x-nueva-cuenta');

    await launch(tester);
    await tap(tester, find.bySemanticsLabel(RegExp('^Abrir calendario')));
    await tap(tester, find.text('2').first);
    await shot(tester, 'x-calendario-seleccion');

    await launch(tester);
    await tap(tester, find.text('Presupuesto').last);
    await tap(tester, find.text('Semana'));
    await shot(tester, 'x-presupuesto-semana');
    await tap(tester, find.text('Informes').last);
    await tap(tester, find.text('Ingresos/gastos'));
    await shot(tester, 'x-informe-fechas');

    // 0.7.3: Evolución con filtro de plazos, aportaciones y selector de hucha desplegado.
    await launch(tester);
    await tap(tester, find.text('Saldo').last);
    await tap(tester, find.text('Fondo indexado'));
    final acct = find.descendant(of: find.byType(Scaffold).last, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Evolución'), 200, scrollable: acct);
    await settle(tester);
    await tap(tester, find.byTooltip('Periodo de la gráfica'));
    await shot(tester, 'x-evolucion-menu');
    await tap(tester, find.text('24 meses').last);
    await shot(tester, 'x-evolucion-24');
    await tester.scrollUntilVisible(find.text('Programar aportación'), 200, scrollable: acct);
    await settle(tester);
    await shot(tester, 'x-aportaciones');
    await tap(tester, find.text('Programar aportación'));
    await shot(tester, 'x-aportacion-asistente');
    await launch(tester);
    await tester.tap(find.text('Presupuesto').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Hoy').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await shot(tester, 'x-hoy-nombre-hucha', wait: false);

    // 0.8.3: todos los informes (y la ayuda de uno).
    for (final t in ReportType.values) {
      await launch(tester);
      await tap(tester, find.text('Informes').last);
      // Tarjeta del informe (no el título del grupo, que a veces se llama igual).
      final list = find.descendant(of: find.byType(ReportsPage), matching: find.byType(Scrollable));
      for (var i = 0; i < 12 && find.descendant(of: find.byType(ReportsPage), matching: find.text(t.title(S('es')))).evaluate().length < (t == ReportType.investments ? 2 : 1); i++) {
        await tester.drag(list.first, const Offset(0, -300));
        await settle(tester);
      }
      await tester.ensureVisible(find.descendant(of: find.byType(ReportsPage), matching: find.text(t.title(S('es')))).last);
      await settle(tester);
      await tester.tap(find.descendant(of: find.byType(ReportsPage), matching: find.text(t.title(S('es')))).last);
      await settle(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await shot(tester, 'x-informe-${t.name}');
      if (t == ReportType.savingsRate) {
        await tap(tester, find.byTooltip('Qué es este informe'));
        await tap(tester, find.text('Más información'));
        await shot(tester, 'x-informe-ayuda');
      }
    }

    // 0.8.3: tema claro.
    await launch(tester, theme: 'light');
    await shot(tester, 'x-claro-hoy');
    await tap(tester, find.text('Saldo').last);
    await shot(tester, 'x-claro-saldo');
    await tap(tester, find.text('Presupuesto').last);
    await shot(tester, 'x-claro-presupuesto');
    await launch(tester, theme: 'light');
    await tap(tester, find.byTooltip('Apuntar movimiento'));
    await tap(tester, find.text('Comida').last);
    await tap(tester, find.text('Restaurantes'));
    await shot(tester, 'x-claro-apuntar');
    await launch(tester, theme: 'light');
    await tap(tester, find.text('Informes').last);
    await tap(tester, find.text('Tasa de ahorro'));
    await shot(tester, 'x-claro-informe');
    await launch(tester, theme: 'light');
    await tap(tester, find.text('Más').last);
    await shot(tester, 'x-claro-mas');

    // 0.8.3: móvil en horizontal.
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.75;
    await launch(tester);
    await shot(tester, 'x-horiz-hoy');
    await tap(tester, find.byTooltip('Apuntar movimiento'));
    await tap(tester, find.text('Comida').last);
    await shot(tester, 'x-horiz-subcat');
    await tap(tester, find.text('Restaurantes'));
    await shot(tester, 'x-horiz-importe');
    await launch(tester);
    await tap(tester, find.text('Saldo').last);
    await shot(tester, 'x-horiz-saldo');
    await tap(tester, find.text('Presupuesto').last);
    await shot(tester, 'x-horiz-presupuesto');
    await launch(tester);
    await tap(tester, find.bySemanticsLabel(RegExp('^Abrir calendario')));
    await shot(tester, 'x-horiz-calendario');
    tester.view.physicalSize = const Size(1080, 2340);

    // ── Tablet (comprobación) ──
    for (final (tag, w, h) in [('h', 1280.0, 800.0), ('v', 800.0, 1280.0)]) {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = Size(w * 2, h * 2);
      await launch(tester);
      await shot(tester, 'x-tablet-$tag-hoy');
      await tap(tester, find.bySemanticsLabel(RegExp('^Abrir calendario')));
      await shot(tester, 'x-tablet-$tag-calendario');
      await launch(tester);
      await tap(tester, find.text('Saldo').last);
      await shot(tester, 'x-tablet-$tag-saldo');
      await tap(tester, find.text('Fondo indexado'));
      await shot(tester, 'x-tablet-$tag-cuenta');
      await launch(tester);
      await tap(tester, find.text('Presupuesto').last);
      await tap(tester, find.byTooltip('Mes anterior'));
      await shot(tester, 'x-tablet-$tag-presupuesto');
      await launch(tester);
      await tap(tester, find.byTooltip('Apuntar movimiento'));
      await tap(tester, find.text('Comida').last);
      await tap(tester, find.text('Restaurantes'));
      await shot(tester, 'x-tablet-$tag-apuntar');
    }

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => db.close());
  });
}

/// Una hucha «Personal» con doce meses de movimientos inventados.
Future<void> _demoData(AppDatabase db, Repository repo, String jarId) async {
  final rnd = Random(7);
  final today = DateTime.now();
  final start = DateTime(today.year, today.month - 11, 1);

  Future<Account> account(String name) => (db.select(db.accounts)..where((a) => a.name.equals(name))).getSingle();
  Future<Category> cat(String name, {String kind = 'expense'}) =>
      (db.select(db.categories)..where((c) => c.name.equals(name) & c.kind.equals(kind) & c.jarId.equals(jarId))).get().then((l) => l.first);

  // Cuentas (las dos de serie más las de ahorro, inversión, cripto y tarjeta).
  await repo.renameJar(jarId, 'Personal');
  final bank = await account('Banco');
  final cash = await account('Efectivo');
  await repo.adjustOpening(jarId: jarId, accountId: bank.id, diff: 185000, currency: 'EUR');
  await repo.adjustOpening(jarId: jarId, accountId: cash.id, diff: 12000, currency: 'EUR');
  final savings = await repo.createAccount(jarId: jarId, name: 'Cuenta Ahorro', group: 'available', currency: 'EUR',
      icon: 'savings', openingMinor: 600000, locale: 'es');
  final fund = await repo.createAccount(jarId: jarId, name: 'Fondo indexado', group: 'investment', currency: 'EUR',
      icon: 'chart', openingMinor: 920000, locale: 'es');
  final btc = await repo.createAccount(jarId: jarId, name: 'Bitcoin', group: 'crypto', currency: 'EUR',
      icon: 'bitcoin', openingMinor: 90000, locale: 'es');
  final visa = await repo.createAccount(jarId: jarId, name: 'Tarjeta Visa', group: 'credit_card', currency: 'EUR',
      icon: 'card', locale: 'es');
  // Los saldos iniciales, al principio del periodo (para que las gráficas tengan historia).
  await db.customUpdate("UPDATE transactions SET date = ? WHERE kind = 'opening'",
      variables: [Variable.withString(dateKey(start))], updates: {db.txns});

  final ids = <String, String>{};
  for (final n in ['Supermercado', 'Restaurantes', 'Cafés', 'Combustible', 'Alquiler o hipoteca', 'Luz', 'Internet', 'Gimnasio',
      'Suscripciones', 'Salidas', 'Ropa', 'Farmacia', 'Transporte público', 'Libros', 'Agua']) {
    ids[n] = (await cat(n)).id;
  }
  final salary = (await cat('Salario', kind: 'income')).id;
  final interest = (await cat('Cuentas remuneradas', kind: 'income')).id;

  Future<void> spend(String c, int cents, DateTime d, {String? acc, String note = ''}) async {
    if (d.isAfter(today)) return;
    await repo.addIncomeExpense(jarId: jarId, kind: 'expense', accountId: acc ?? bank.id, currency: 'EUR',
        split: [(ids[c]!, cents)], date: dateKey(d), note: note);
  }

  Future<void> earn(String c, int cents, DateTime d, {String? acc}) async {
    if (d.isAfter(today)) return;
    await repo.addIncomeExpense(jarId: jarId, kind: 'income', accountId: acc ?? bank.id, currency: 'EUR',
        split: [(c, cents)], date: dateKey(d));
  }

  int around(int base, int spread) => base + rnd.nextInt(spread * 2 + 1) - spread;

  for (var m = 0; m < 12; m++) {
    final y = start.year, mo = start.month + m;
    DateTime day(int d) => DateTime(y, mo, d);
    await earn(salary, 215000, day(1));
    await earn(interest, around(1100, 60), day(1), acc: savings);
    await spend('Alquiler o hipoteca', 75000, day(2));
    if (!day(1).isAfter(today)) {
      await repo.addTransfer(jarId: jarId, fromAccountId: bank.id, toAccountId: cash.id, amountMinor: 20000, currency: 'EUR',
          date: dateKey(day(1)), note: 'Cajero');
    }
    if (!day(3).isAfter(today)) {
      await repo.addTransfer(jarId: jarId, fromAccountId: bank.id, toAccountId: fund, amountMinor: 15000, currency: 'EUR', date: dateKey(day(3)));
    }
    await spend('Gimnasio', 3900, day(3));
    await spend('Internet', 3500, day(5));
    await spend('Luz', around(5200, 1400), day(8));
    if (m.isEven) await spend('Agua', around(2400, 300), day(12));
    await spend('Suscripciones', 1299, day(15), acc: visa, note: 'Plataforma de series');
    for (final d in [4, 11, 18, 25]) {
      await spend('Supermercado', around(6800, 2400), day(d), acc: d == 18 ? cash.id : bank.id);
    }
    for (final d in [6, 14, 22]) {
      await spend('Cafés', around(320, 60), day(d), acc: cash.id);
    }
    for (final d in [9, 20, 27]) {
      await spend('Restaurantes', around(3400, 1500), day(d), acc: visa);
    }
    await spend('Combustible', around(5800, 600), day(10));
    await spend('Combustible', around(5600, 600), day(24));
    await spend('Salidas', around(4500, 2000), day(16), acc: visa);
    if (m % 3 == 1) await spend('Ropa', around(8900, 3000), day(19), acc: visa);
    if (m % 2 == 1) await spend('Farmacia', around(1600, 600), day(13), acc: cash.id);
    if (m == 4) await spend('Libros', 2490, day(21));
    await spend('Transporte público', 2000, day(7), acc: cash.id);
    // El fondo y el bitcoin se revalorizan (o no) cada mes.
    for (final (acc, base, spread) in [(fund, 9000, 14000), (btc, 3000, 9000)]) {
      final d = DateTime(y, mo + 1, 0);
      if (d.isAfter(today)) continue;
      final b = (await repo.watchAccounts(jarId).first).firstWhere((x) => x.account.id == acc);
      await repo.adjustBalance(jarId: jarId, accountId: acc, targetMinor: b.balanceMinor + around(base, spread),
          currentMinor: b.balanceMinor, currency: 'EUR');
      await db.customUpdate("UPDATE transactions SET date = ? WHERE kind = 'adjustment' AND date = ?",
          variables: [Variable.withString(dateKey(d)), Variable.withString(dateKey(today))], updates: {db.txns});
    }
  }
  // Hoy: un café (la compra semanal ya cae algún día de la semana).
  await spend('Cafés', 280, today, acc: cash.id);
  // La tarjeta se paga desde el banco.
  final visaBal = (await repo.watchAccounts(jarId).first).firstWhere((x) => x.account.id == visa).balanceMinor;
  await repo.addTransfer(jarId: jarId, fromAccountId: bank.id, toAccountId: visa, amountMinor: -visaBal - 4000, currency: 'EUR',
      date: dateKey(addDays(today, -2)));

  // Programados: lo de mañana sale en Hoy.
  final tomorrow = addDays(today, 1);
  await repo.createSchedule(jarId: jarId, kind: 'expense', accountId: visa, categoryId: ids['Suscripciones'], amountMinor: 999,
      note: 'Música', startDate: dateKey(tomorrow));
  await repo.createSchedule(jarId: jarId, kind: 'expense', accountId: bank.id, categoryId: ids['Gimnasio'], amountMinor: 3900,
      startDate: dateKey(DateTime(today.year, today.month + 1, 3)));
  await repo.createSchedule(jarId: jarId, kind: 'transfer', accountId: bank.id, toAccountId: fund, amountMinor: 15000,
      note: 'Aportación al fondo', startDate: dateKey(DateTime(today.year, today.month + 1, 3)));
  await repo.setInterestRule(jarId: jarId, accountId: savings, rate: '2.25', rateType: 'apy', frequency: 'monthly', payDay: 1,
      compound: true, basis: 'average', withholdingPct: '19', incomeCategoryId: interest, autoConfirm: false);

  // Presupuesto mensual desde el principio del periodo.
  for (final (name, limit) in [('Comida', 45000), ('Transporte', 15000), ('Ocio', 12000), ('Casa', 90000), ('Compras', 10000), ('Salud', 6000)]) {
    await repo.setBudget(jarId: jarId, categoryId: (await (db.select(db.categories)
              ..where((c) => c.name.equals(name) & c.parentId.isNull() & c.kind.equals('expense')))
            .getSingle())
        .id, amountMinor: limit);
  }
  await db.customUpdate('UPDATE budget_items SET valid_from = ?',
      variables: [Variable.withString(dateKey(start))], updates: {db.budgetItems});

  // El fondo se sigue por participaciones (precio manual: las capturas no usan internet).
  final fundBalance = (await repo.watchAccounts(jarId).first).firstWhere((x) => x.account.id == fund).balanceMinor;
  const price = 37.4182;
  await Investments(repo).setupFund(accountId: fund, name: 'Fondo indexado MSCI World', isinOrSymbol: 'IE00B4L5Y983',
      units: double.parse((fundBalance / 100 / price).toStringAsFixed(4)), price: price);

  // Deudas: a Lucía le presté para el viaje (vence pronto y ya devolvió una parte); Carlos me prestó para un concierto.
  final debts = Debts(repo);
  final lucia = await debts.contactNamed(jarId, 'Lucía');
  // Cada deuda es su propia cuenta, con su concepto.
  final lr = await debts.newDebtAccount(jarId, lucia,
      receivable: true, locale: 'es', concept: 'Viaje a Lisboa', dueDate: dateKey(today.add(const Duration(days: 5))));
  await debts.lend(jarId: jarId, contactId: lucia, accountId: bank.id, amountMinor: 45000, date: dateKey(today.subtract(const Duration(days: 40))),
      locale: 'es', intoDebtId: lr.id);
  await debts.repay(debt: lr, accountId: bank.id, amountMinor: 15000, date: dateKey(today.subtract(const Duration(days: 10))));
  final carlos = await debts.contactNamed(jarId, 'Carlos');
  await debts.borrow(jarId: jarId, contactId: carlos, accountId: cash.id, amountMinor: 6000, date: dateKey(today.subtract(const Duration(days: 3))),
      locale: 'es', note: 'Entradas del concierto');
  final marta = await debts.contactNamed(jarId, 'Marta');
  final mr = await debts.newDebtAccount(jarId, marta, receivable: true, locale: 'es', concept: 'Cena');
  await debts.lend(jarId: jarId, contactId: marta, accountId: bank.id, amountMinor: 2000, date: dateKey(today.subtract(const Duration(days: 90))),
      locale: 'es', intoDebtId: mr.id);
  await debts.repay(debt: mr, accountId: bank.id, amountMinor: 2000, date: dateKey(today.subtract(const Duration(days: 60))));
}

/// Precios de demostración para las capturas (sin internet).
class _DemoPrices implements PriceSource {
  @override
  Future<List<PriceQuote>> search(String query, {String? currency, bool crypto = false}) async => [
        PriceQuote(symbol: 'cg:bitcoin@eur', name: 'Bitcoin (BTC)', currency: 'EUR', price: 47942, date: DateTime.now(), exchange: 'CoinGecko', type: 'crypto'),
        PriceQuote(symbol: 'cg:wrapped-bitcoin@eur', name: 'Wrapped Bitcoin (WBTC)', currency: 'EUR', price: 47880.5, date: DateTime.now(), exchange: 'CoinGecko', type: 'crypto'),
        PriceQuote(symbol: 'BTC-USD', name: 'Bitcoin USD', currency: 'USD', price: 51179.73, date: DateTime.now(), exchange: 'CCC', type: 'crypto'),
      ];

  @override
  Future<List<(DateTime, double)>> history(String symbol, DateTime from) async => const [];

  @override
  Future<List<(DateTime, double)>> fxHistory(String from, String to, DateTime start) async => [(start, 0.92)];
}
