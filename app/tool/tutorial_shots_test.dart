import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/investments.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/main.dart';
import 'package:tupucash/state/providers.dart';
import 'package:tupucash/ui/guide.dart';

/// Capturas de comprobación de la 0.8.4: introducción, tutoriales, iconos y programados con hora.
/// flutter test tool/tutorial_shots_test.dart  (CHECK_DIR=… para elegir carpeta)
void main() {
  const shotKey = ValueKey('shot');
  setUpAll(() async {
    await (FontLoader('PlusJakartaSans')..addFont(rootBundle.load('assets/fonts/PlusJakartaSans.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    await (FontLoader('packages/material_symbols_icons/MaterialSymbolsRounded')
          ..addFont(rootBundle.load('packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf')))
        .load();
  });

  late AppDatabase db;
  late Repository repo;
  late String jarId;

  Future<void> step(WidgetTester tester, [int ms = 900]) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shot(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(shotKey));
    await tester.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 1);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      final dir = Platform.environment['CHECK_DIR'] ?? '../docs/screenshots/check';
      File('$dir/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> launch(WidgetTester tester, {bool intro = false, String theme = 'dark'}) async {
    resetGuideTargets();
    await tester.pumpWidget(RepaintBoundary(
      key: shotKey,
      child: ProviderScope(
        key: UniqueKey(),
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          showIntroProvider.overrideWithValue(intro),
          initialSettingsProvider.overrideWithValue(AppSettings(accent: 'green', theme: theme, locale: 'es', jarId: jarId)),
        ],
        child: const TupuCashApp(),
      ),
    ));
    await step(tester, 1500);
  }

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text('Siguiente').last);
    await step(tester, 900);
  }

  Future<void> through(WidgetTester tester, Finder f) async {
    await tester.tap(f, warnIfMissed: false);
    await step(tester, 1600);
  }

  Future<void> freshDb(WidgetTester tester) => tester.runAsync(() async {
        db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
        repo = Repository(db);
        jarId = await repo.ensureDefaultJar('es');
      });

  for (final theme in ['dark', 'light']) {
    testWidgets('guía $theme', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      await freshDb(tester);
      await launch(tester, intro: true, theme: theme);
      await step(tester, 1500);
      await shot(tester, 'x-guia-$theme-0');
      await next(tester);
      await shot(tester, 'x-guia-$theme-1');
      await next(tester);
      await shot(tester, 'x-guia-$theme-2');
      await through(tester, find.byTooltip('Apuntar movimiento'));
      await shot(tester, 'x-guia-$theme-3');
      await next(tester);
      await shot(tester, 'x-guia-$theme-4');
      await through(tester, find.text('Comida').last);
      await through(tester, find.text('Supermercado'));
      await shot(tester, 'x-guia-$theme-5');
      await next(tester);
      await shot(tester, 'x-guia-$theme-6');
      await next(tester);
      await shot(tester, 'x-guia-$theme-7');
      await tester.tap(find.text('Salir').last);
      await step(tester, 2000);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => db.close());
    });
  }

  testWidgets('pantallas 0.8.5', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    await freshDb(tester);
    await launch(tester);
    await shot(tester, 'x-085-hoy');
    await tester.tap(find.text('Informes').last);
    await step(tester);
    await shot(tester, 'x-085-informes');
    await tester.tap(find.text('Más').last);
    await step(tester);
    await shot(tester, 'x-085-mas');
    await tester.tap(find.text('Ajustes'));
    await step(tester);
    await shot(tester, 'x-085-ajustes');
    await tester.tap(find.byTooltip('Atrás'));
    await step(tester);
    await tester.tap(find.text('Tutoriales'));
    await step(tester);
    await tester.tap(find.text('Presupuesto').last);
    await step(tester);
    await shot(tester, 'x-085-guiame');
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => db.close());
  });

  testWidgets('guía horizontal', (tester) async {
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.75;
    await freshDb(tester);
    await launch(tester, intro: true);
    await step(tester, 1500);
    await next(tester);
    await next(tester);
    await shot(tester, 'x-guia-horiz');
    await tester.tap(find.text('Salir').last);
    await step(tester, 2000);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => db.close());
  });

  testWidgets('0.8.6: entrada rápida, selector de cuentas y cripto en unidades', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    await freshDb(tester);
    await tester.runAsync(() async {
      final btc = await repo.createAccount(jarId: jarId, name: 'BTC wirex', group: 'crypto', currency: 'EUR', icon: 'bitcoin', locale: 'es');
      await Investments(repo).setupFund(accountId: btc, name: 'Bitcoin (BTC)', isinOrSymbol: '', units: 0.01, price: 80000, kind: 'crypto', scale: 8);
      await repo.createAccount(jarId: jarId, name: 'Fondo', group: 'investment', currency: 'EUR', icon: 'chart', locale: 'es');
    });
    await launch(tester);
    await tester.tap(find.byTooltip('Apuntar movimiento'));
    await step(tester);
    await tester.tap(find.text('Comida').last);
    await step(tester);
    await tester.tap(find.text('Supermercado'));
    await step(tester);
    await shot(tester, 'x-086-apuntar');
    await tester.tap(find.text('Efectivo'));
    await step(tester);
    await shot(tester, 'x-086-selector');
    await tester.tapAt(const Offset(20, 20));
    await step(tester);
    // Ingreso en BTC.
    await launch(tester);
    await tester.tap(find.byTooltip('Apuntar movimiento'));
    await step(tester);
    await tester.tap(find.text('Ingreso'));
    await step(tester);
    await tester.tap(find.text('Salario').last);
    await step(tester);
    await tester.tap(find.text('Efectivo'));
    await step(tester);
    await tester.tap(find.text('BTC wirex'));
    await step(tester);
    await tester.tap(find.text('BTC'));
    await step(tester);
    for (final k in ['0', ',', '0', '0', '0', '0', '0', '2']) {
      await tester.tap(find.text(k).last);
      await tester.pump();
    }
    await step(tester);
    await shot(tester, 'x-086-btc');
    await tester.tap(find.textContaining('Guardar ingreso'));
    await step(tester, 1500);
    await shot(tester, 'x-086-hoy-btc');
    await tester.tap(find.text('Salario').last);
    await step(tester);
    await tester.tap(find.text('Editar').last);
    await step(tester, 1500);
    await shot(tester, 'x-086-editar-btc');
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => db.close());
  });
}
