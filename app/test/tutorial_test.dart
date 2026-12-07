import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/main.dart';
import 'package:tupucash/state/providers.dart';
import 'package:tupucash/ui/guide.dart';
import 'package:tupucash/ui/tutorial.dart';

/// Introducción guiada (primera vez) y Más → Tutoriales (guiadas o para leer).
void main() {
  setUpAll(() async {
    final loader = FontLoader('PlusJakartaSans')..addFont(rootBundle.load('assets/fonts/PlusJakartaSans.ttf'));
    await loader.load();
  });

  late AppDatabase db;
  late Repository repo;
  late String jarId;

  // La guía se redibuja en cada fotograma (no se «asienta»): el reloj se avanza a mano, dejando correr la BD.
  Future<void> step(WidgetTester tester, [int ms = 700]) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpApp(WidgetTester tester, {required bool intro, bool simple = false, Size size = const Size(1080, 2340)}) async {
    await tester.runAsync(() async {
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      repo = Repository(db);
      jarId = await repo.ensureDefaultJar('es');
    });
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    resetGuideTargets();
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        showIntroProvider.overrideWithValue(intro),
        initialSettingsProvider.overrideWithValue(AppSettings(accent: 'green', theme: 'dark', locale: 'es', jarId: jarId, simple: simple)),
      ],
      child: const TupuCashApp(),
    ));
    await step(tester, 2000);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => db.close());
  }

  Future<List<String>> jarNames() async => [for (final j in await (db.select(db.jars)..where((j) => j.deletedAt.isNull())).get()) j.name];

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text('Siguiente').last);
    await step(tester);
  }

  /// Toca un elemento de la app (a través del hueco de la guía) y espera al paso siguiente.
  Future<void> tapThrough(WidgetTester tester, Finder f, [int ms = 1500]) async {
    await tester.tap(f, warnIfMissed: false);
    await step(tester, ms);
  }

  testWidgets('primera vez: introducción guiada sobre la app, en una hucha de prácticas que se borra al acabar', (tester) async {
    await pumpApp(tester, intro: true);
    expect(find.textContaining('¡Bienvenido a TupuCash!'), findsOneWidget);
    await tester.runAsync(() async {
      expect(await jarNames(), containsAll(['Personal', 'Prácticas']));
      expect((await repo.readPrefs())['tutorialDone'], '1', reason: 'no vuelve a salir sola');
    });
    await next(tester);
    expect(find.textContaining('Esta es tu hucha'), findsOneWidget);
    await next(tester);
    // Fuera del hueco no se puede tocar nada: «Más» no responde.
    expect(find.textContaining('Con este botón apuntas'), findsOneWidget);
    await tapThrough(tester, find.text('Más').last, 600);
    expect(find.textContaining('Con este botón apuntas'), findsOneWidget);
    await tapThrough(tester, find.byTooltip('Apuntar movimiento'));
    expect(find.textContaining('Arriba eliges el tipo'), findsOneWidget);
    await next(tester);
    await tapThrough(tester, find.text('Comida').last);
    expect(find.textContaining('Si tiene subcategorías'), findsOneWidget);
    await tapThrough(tester, find.text('Supermercado'));
    expect(find.textContaining('Escribe el importe'), findsOneWidget);
    for (final k in ['1', '2']) {
      await tester.tap(find.text(k).last, warnIfMissed: false);
      await tester.pump();
    }
    await next(tester);
    expect(find.textContaining('La cuenta de la que sale'), findsOneWidget);
    await next(tester);
    await tapThrough(tester, find.textContaining('Guardar gasto'), 2500);
    expect(find.textContaining('¡Apuntado!'), findsOneWidget);
    await tapThrough(tester, find.text('Saldo').last);
    expect(find.textContaining('Tu patrimonio'), findsOneWidget);
    await next(tester);
    expect(find.textContaining('Aquí creas tus cuentas'), findsOneWidget);
    await next(tester);
    await tapThrough(tester, find.text('Presupuesto').last);
    expect(find.textContaining('para poner un límite'), findsOneWidget);
    await next(tester);
    await tapThrough(tester, find.text('Informes').last);
    expect(find.textContaining('Informes agrupados'), findsOneWidget);
    await next(tester);
    await tapThrough(tester, find.text('Más').last);
    expect(find.textContaining('Copias: la app guarda'), findsOneWidget);
    await next(tester);
    expect(find.text('Activar avisos'), findsOneWidget);
    await next(tester);
    await next(tester);
    expect(find.textContaining('La hucha de prácticas se borra'), findsOneWidget);
    await tester.tap(find.text('Listo').last);
    await step(tester, 2000);
    await tester.runAsync(() async {
      expect(await jarNames(), ['Personal'], reason: 'la de prácticas se borra entera');
      expect((await db.select(db.jars).get()).length, 1, reason: 'ni siquiera queda en la papelera');
      final txns = await (db.select(db.txns)..where((t) => t.jarId.equals(jarId))).get();
      expect(txns.where((t) => t.kind == 'expense'), isEmpty, reason: 'lo practicado no toca tus datos');
    });
    expect(find.textContaining('Siguiente'), findsNothing);
    await finish(tester);
  });

  testWidgets('se puede salir en cualquier paso; en modo sencillo no hay Informes', (tester) async {
    await pumpApp(tester, intro: true, simple: true);
    await next(tester);
    await next(tester);
    await tapThrough(tester, find.byTooltip('Apuntar movimiento'));
    await tester.tap(find.text('Salir').last);
    await step(tester, 2000);
    expect(find.text('Siguiente'), findsNothing);
    expect(find.byTooltip('Apuntar movimiento'), findsOneWidget, reason: 'vuelve a la pantalla principal');
    await tester.runAsync(() async => expect(await jarNames(), ['Personal']));
    await finish(tester);
  });

  test('si la app se cerró a medias, la hucha de prácticas se borra al volver', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = Repository(db);
    final jarId = await repo.ensureDefaultJar('es');
    Future<List<String>> names() async => [for (final j in await (db.select(db.jars)..where((j) => j.deletedAt.isNull())).get()) j.name];
    final id = await PracticeJar.create(repo, jarId, 'es');
    expect(await names(), contains('Prácticas'));
    final cat = await (db.select(db.categories)..where((c) => c.jarId.equals(id))).get();
    final acc = await (db.select(db.accounts)..where((a) => a.jarId.equals(id))).get();
    await repo.addIncomeExpense(jarId: id, kind: 'expense', accountId: acc.first.id, currency: 'EUR', split: [(cat.first.id, 500)], date: '2026-12-06');
    expect(await PracticeJar.cleanup(repo), jarId);
    expect(await names(), ['Personal']);
    expect((await (db.select(db.txns)..where((t) => t.jarId.equals(id))).get()), isEmpty);
    expect((await (db.select(db.categories)..where((c) => c.jarId.equals(id))).get()), isEmpty);
    expect(await PracticeJar.cleanup(repo), isNull, reason: 'no queda nada que limpiar');
    await db.close();
  });

  testWidgets('Más → Tutoriales: cada guía se puede leer o hacer guiada', (tester) async {
    await pumpApp(tester, intro: false);
    expect(find.textContaining('¡Bienvenido'), findsNothing);
    await tester.tap(find.text('Más').last);
    await step(tester);
    await tester.scrollUntilVisible(find.text('Tutoriales'), 300, scrollable: find.byType(Scrollable).last);
    await tester.ensureVisible(find.text('Tutoriales'));
    await tester.pump();
    await tester.tap(find.text('Tutoriales'));
    await step(tester);
    final list = guides(tester.element(find.byType(TutorialsPage)));
    expect(list.length, 11);
    // Leer: todas las páginas de todas las guías.
    for (final g in list) {
      await tester.ensureVisible(find.text(g.title).last);
      await tester.tap(find.text(g.title).last);
      await step(tester);
      await tester.tap(find.text('Leer'));
      await step(tester);
      expect(find.text(g.steps.first.title), findsOneWidget, reason: g.title);
      for (var i = 1; i < g.steps.length; i++) {
        await next(tester);
        expect(find.text(g.steps[i].title), findsWidgets, reason: '${g.title} · paso $i');
      }
      await tester.tap(find.text('Listo'));
      await step(tester);
    }
    // Guiada: Presupuesto, de principio a fin.
    await tester.tap(find.text('Presupuesto').last);
    await step(tester);
    await tester.tap(find.text('Guíame'));
    await step(tester, 2000);
    expect(find.byType(TutorialsPage), findsNothing, reason: 'la guía empieza en la pantalla principal');
    await next(tester);
    await tapThrough(tester, find.text('Presupuesto').last);
    expect(find.textContaining('Elige el periodo'), findsOneWidget);
    await next(tester);
    await tapThrough(tester, find.text('Editar').last);
    expect(find.textContaining('escribe su límite'), findsOneWidget);
    await next(tester);
    await tester.tap(find.text('Listo').last);
    await step(tester, 2000);
    await tester.runAsync(() async => expect(await jarNames(), ['Personal']));
    // Otra guía en la misma sesión (sin hucha de prácticas: Copias y seguridad).
    await tester.tap(find.text('Más').last);
    await step(tester);
    await tester.scrollUntilVisible(find.text('Tutoriales'), 300, scrollable: find.byType(Scrollable).last);
    await tester.ensureVisible(find.text('Tutoriales'));
    await tester.pump();
    await tester.tap(find.text('Tutoriales'));
    await step(tester);
    await tester.tap(find.text('Copias y seguridad').last);
    await step(tester);
    await tester.tap(find.text('Guíame'));
    await step(tester, 2000);
    expect(find.textContaining('Copias y seguridad.'), findsOneWidget);
    await next(tester);
    await tapThrough(tester, find.text('Más').last);
    await tapThrough(tester, find.text('Copias').last, 2500);
    expect(find.textContaining('Copia automática en el móvil'), findsOneWidget);
    await tester.tap(find.text('Salir').last);
    await step(tester, 2000);
    await tester.runAsync(() async => expect(await jarNames(), ['Personal']));
    await finish(tester);
  });

  testWidgets('guía de programados: repetir con hora, guardar y verlo en Programados', (tester) async {
    await pumpApp(tester, intro: false);
    await tester.tap(find.text('Más').last);
    await step(tester);
    await tester.scrollUntilVisible(find.text('Tutoriales'), 300, scrollable: find.byType(Scrollable).last);
    await tester.ensureVisible(find.text('Tutoriales'));
    await tester.pump();
    await tester.tap(find.text('Tutoriales'));
    await step(tester);
    await tester.tap(find.text('Programados y avisos').last);
    await step(tester);
    await tester.tap(find.text('Guíame'));
    await step(tester, 2000);
    await next(tester);
    await tapThrough(tester, find.byTooltip('Apuntar movimiento'));
    await tapThrough(tester, find.text('Comida').last);
    await tapThrough(tester, find.text('Supermercado'));
    for (final k in ['3', '0']) {
      await tester.tap(find.text(k).last, warnIfMissed: false);
      await tester.pump();
    }
    await next(tester);
    expect(find.textContaining('Toca «Repetir»'), findsOneWidget);
    await tapThrough(tester, find.text('Repetir'));
    expect(find.textContaining('Elige cada cuánto'), findsOneWidget);
    await tapThrough(tester, find.text('Cada mes'));
    expect(find.textContaining('Ponle hora'), findsOneWidget);
    await next(tester);
    expect(find.textContaining('Automático: se apunta solo'), findsOneWidget);
    await next(tester);
    await tapThrough(tester, find.text('Guardar').last);
    expect(find.textContaining('Y guarda el movimiento'), findsOneWidget);
    await tapThrough(tester, find.textContaining('Guardar gasto'), 2500);
    await tapThrough(tester, find.text('Más').last);
    await tapThrough(tester, find.text('Programados').last);
    expect(find.textContaining('Toca uno para cambiar'), findsOneWidget);
    expect(find.text('Supermercado'), findsWidgets, reason: 'el programado de prácticas está en la lista');
    await next(tester);
    await tester.tap(find.text('Listo').last);
    await step(tester, 2000);
    await tester.runAsync(() async {
      expect(await jarNames(), ['Personal']);
      expect(await (db.select(db.schedules)).get(), isEmpty, reason: 'se borró con la hucha de prácticas');
    });
    await finish(tester);
  });

  testWidgets('en modo sencillo las guías son solo guiadas', (tester) async {
    await pumpApp(tester, intro: false, simple: true);
    await tester.tap(find.text('Más').last);
    await step(tester);
    await tester.scrollUntilVisible(find.text('Tutoriales'), 300, scrollable: find.byType(Scrollable).last);
    await tester.ensureVisible(find.text('Tutoriales'));
    await tester.pump();
    await tester.tap(find.text('Tutoriales'));
    await step(tester);
    await tester.tap(find.text('Apuntar movimientos'));
    await step(tester, 2000);
    expect(find.text('Leer'), findsNothing);
    expect(find.textContaining('Practicarás en una hucha'), findsOneWidget);
    await tester.tap(find.text('Salir').last);
    await step(tester, 2000);
    await finish(tester);
  });

  testWidgets('en el móvil apaisado la guía también se ve', (tester) async {
    await pumpApp(tester, intro: true, size: const Size(2340, 1080));
    expect(find.textContaining('¡Bienvenido'), findsOneWidget);
    await next(tester);
    await next(tester);
    await tapThrough(tester, find.byTooltip('Apuntar movimiento'));
    expect(find.textContaining('Arriba eliges'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Salir').last);
    await step(tester, 2000);
    await finish(tester);
  });
}
