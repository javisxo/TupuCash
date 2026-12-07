import 'dart:io';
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
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/main.dart';
import 'package:tupucash/state/providers.dart';
import 'package:tupucash/ui/guide.dart';
import 'package:tupucash/ui/more.dart' show MorePage;

/// Las pantallas, hojas y diálogos principales en tres tamaños: móvil estrecho con letra grande, móvil normal y
/// tablet. Si algo se desborda (como pasó con los colores de la hucha), Flutter lo avisa y el test falla.
/// Con `SHOTS_DIR=carpeta` guarda además una captura de cada paso para revisarlas a ojo.
void main() {
  const shotKey = ValueKey('shot');
  final shotsDir = Platform.environment['SHOTS_DIR'];

  setUpAll(() async {
    await (FontLoader('PlusJakartaSans')..addFont(rootBundle.load('assets/fonts/PlusJakartaSans.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    await (FontLoader('packages/material_symbols_icons/MaterialSymbolsRounded')
          ..addFont(rootBundle.load('packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf')))
        .load();
  });

  // (nombre, ancho, alto en dp, píxeles por dp, escala de la letra)
  const sizes = [
    ('movil-estrecho', 360.0, 760.0, 3.0, 1.3),
    ('movil', 411.0, 891.0, 2.625, 1.0),
    ('tablet', 800.0, 1280.0, 2.0, 1.0),
  ];

  for (final (name, w, h, dpr, text) in sizes) {
    testWidgets('pantallas y diálogos sin desbordes: $name', (tester) async {
      tester.view.physicalSize = Size(w * dpr, h * dpr);
      tester.view.devicePixelRatio = dpr;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      late AppDatabase db;
      late Repository repo;
      late String jarId;
      await tester.runAsync(() async {
        db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
        repo = Repository(db);
        jarId = await repo.ensureDefaultJar('es');
        final acc = await repo.createAccount(jarId: jarId, name: 'Cuenta corriente con nombre largo', group: 'available', currency: 'EUR', openingMinor: 250000, locale: 'es');
        final cat = (await db.select(db.categories).get()).firstWhere((c) => c.kind == 'expense').id;
        await repo.addIncomeExpense(jarId: jarId, kind: 'expense', accountId: acc, currency: 'EUR', split: [(cat, 123456)], date: dateKey(DateTime.now()), note: 'Una nota bastante larga para ver cómo se corta');
        await repo.setPref('tutorialDone', '1');
      });

      Future<void> step([int ms = 900]) async {
        for (var i = 0; i < ms ~/ 100; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      var n = 0;
      Future<void> shot(String what) async {
        if (shotsDir == null) return;
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(shotKey));
        final file = '$shotsDir/$name-${(n++).toString().padLeft(2, '0')}-$what.png';
        await tester.runAsync(() async {
          final img = await boundary.toImage(pixelRatio: 1);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File(file)
            ..createSync(recursive: true)
            ..writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      Future<void> tap(Finder f, [int ms = 900]) async {
        await tester.ensureVisible(f.last);
        await tester.pump();
        await tester.tap(f.last, warnIfMissed: false);
        await step(ms);
      }

      Future<void> back() => tap(find.byTooltip('Atrás'));

      resetGuideTargets();
      await tester.pumpWidget(RepaintBoundary(
        key: shotKey,
        child: ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            initialSettingsProvider.overrideWithValue(AppSettings(accent: 'green', theme: 'dark', locale: 'es', jarId: jarId)),
          ],
          child: const TupuCashApp(),
        ),
      ));
      await step(1500);
      await shot('hoy');

      // Menú de un movimiento y confirmar el borrado.
      await tap(find.textContaining('Una nota bastante larga'));
      await shot('acciones-movimiento');
      await tap(find.text('Borrar'));
      await shot('borrar');
      await tap(find.text('Cancelar'));
      await tester.tapAt(const Offset(10, 10));
      await step();

      // Apuntar: categorías, teclado y elegir cuenta.
      await tap(find.byTooltip('Apuntar movimiento'), 1200);
      await shot('apuntar-categorias');
      await tap(find.text('Comida'));
      await shot('apuntar-subcategorias');
      await tap(find.text('Supermercado'));
      await shot('apuntar-teclado');
      await tap(find.text('Cuenta'));
      await shot('elegir-cuenta');
      await tester.tapAt(const Offset(10, 10));
      await step();
      // Atrás hasta salir: lo escrito queda como borrador (barra rojiza encima de la navegación).
      while (find.byTooltip('Atrás').evaluate().isNotEmpty) {
        await back();
      }
      await tester.binding.handlePopRoute();
      await step(1200);
      expect(find.text('Borrador guardado'), findsOneWidget);
      await shot('borrador');
      // «+» con borrador: seguir o empezar de nuevo.
      await tap(find.byTooltip('Apuntar movimiento'));
      await shot('borrador-pregunta');
      await tap(find.text('Empezar de nuevo'), 1200);
      // Modo deuda: persona nueva → qué pasa → importe.
      await tap(find.text('Deuda'));
      await shot('deuda-personas');
      await tester.enterText(find.byKey(const ValueKey('person-search')), 'Ayuntamiento de Villanueva de la Cañada');
      await step();
      await tap(find.textContaining('Nueva: «Ayuntamiento'));
      await shot('deuda-acciones');
      await tap(find.text('Le presto'));
      await shot('deuda-importe');
      while (find.byTooltip('Atrás').evaluate().isNotEmpty) {
        await back();
      }
      await tester.binding.handlePopRoute();
      await step(1200);
      await tap(find.byTooltip('Descartar borrador'));
      expect(find.text('Borrador guardado'), findsNothing);

      for (final tab in ['Saldo', 'Presupuesto', 'Informes']) {
        await tap(find.text(tab), 1200);
        await shot(tab.toLowerCase());
      }
      await tap(find.text('Más'));
      await shot('mas');

      // Selector de huchas y crear una nueva (con su diálogo de color).
      await tap(find.text('Cambiar de hucha'));
      await shot('elegir-hucha');
      await tap(find.textContaining('Nueva hucha'));
      await tester.enterText(find.byType(TextField).last, 'Negocio con un nombre largo');
      await tap(find.text('Guardar'));
      await shot('color-hucha');
      await tap(find.text('Guardar'), 1500);

      // Hoy: deslizar sobre la etiqueta de la hucha cambia a la otra; el selector, con las dos.
      await tap(find.text('Hoy'), 1200);
      expect(find.text('Negocio con un nombre largo'), findsWidgets);
      await tester.fling(find.byTooltip('Cambiar de hucha'), const Offset(0, -80), 900);
      await step(1500);
      expect(find.text('Personal'), findsWidgets, reason: 'deslizar sobre la hucha cambia a la siguiente');
      await shot('hoy-tras-deslizar');
      await tap(find.byTooltip('Cambiar de hucha')); // tras cambiar, la etiqueta está desplegada: un toque abre
      expect(find.text('Gestionar huchas'), findsOneWidget);
      await shot('elegir-hucha-dos');
      await tester.tapAt(const Offset(10, 10));
      await step();
      await tap(find.text('Más'));

      // Más puede haberse quedado desplazado hacia abajo: subir hasta Sincronizar.
      await tester.scrollUntilVisible(find.text('Sincronizar'), -200,
          scrollable: find.descendant(of: find.byType(MorePage), matching: find.byType(Scrollable)).first);
      await tap(find.text('Sincronizar'));
      await shot('sincronizar');
      await back();
      await tap(find.text('Ajustes'));
      await shot('ajustes');
      await back();

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => db.close());
    });
  }
}
