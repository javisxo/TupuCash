import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/state/providers.dart';
import 'package:tupucash/ui/csv_import_page.dart';
import 'package:tupucash/ui/import_page.dart';
import 'package:tupucash/ui/theme.dart';

import 'csv_import_test.dart' show bankCsv, bluecoinsCsv;
import 'money_pro_test.dart' show fakeBackup;
import 'monefy_backup_test.dart' show fakeMonefyBackup;

void main() {
  setUpAll(() async {
    final loader = FontLoader('PlusJakartaSans')..addFont(rootBundle.load('assets/fonts/PlusJakartaSans.ttf'));
    await loader.load();
  });

  testWidgets('pantalla de importar: resumen, importar y saldos', (tester) async {
    late AppDatabase db;
    late Repository repo;
    late String jarId;
    late Directory dir;
    late Uint8List bytes;
    await tester.runAsync(() async {
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      repo = Repository(db);
      jarId = await repo.ensureDefaultJar('es');
      dir = await Directory.systemTemp.createTemp('mpui');
      bytes = await fakeBackup(dir, cajaStored: 2000); // Caja no cuadra a propósito
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        initialSettingsProvider.overrideWithValue(AppSettings(accent: 'green', theme: 'dark', locale: 'es', jarId: jarId)),
      ],
      child: MaterialApp(
        theme: buildTheme(Accent.all.first),
        locale: const Locale('es'),
        supportedLocales: const [Locale('es'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ImportMoneyProPage(pickBytes: () async => bytes, tempDir: dir),
      ),
    ));
    await tester.pump();
    expect(find.text('Elegir archivo .back'), findsOneWidget);

    await tapAndWait(tester, find.text('Elegir archivo .back'), find.text('Prueba'));
    expect(find.text('Prueba'), findsOneWidget);
    expect(find.text('3 cuentas'), findsOneWidget);
    expect(find.text('7 categorías (1 sin usar)'), findsOneWidget);
    expect(find.textContaining('1 fotos'), findsOneWidget);

    await tapAndWait(tester, find.text('Importar'), find.text('Importación terminada'));
    expect(find.text('Importación terminada'), findsOneWidget);
    expect(find.text('La hucha «Personal» estaba vacía y se ha quitado.'), findsOneWidget);
    expect(find.text('Caja'), findsOneWidget, reason: 'la cuenta que no cuadra aparece');

    await tapAndWait(tester, find.text('Ajustar a los saldos de Money Pro'), find.text('Saldos ajustados'));
    expect(find.text('Saldos ajustados'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    await tester.runAsync(() async {
      final jars = await (db.select(db.jars)..where((j) => j.deletedAt.isNull())).get();
      expect(jars.map((j) => j.name), ['Prueba'], reason: 'la «Personal» de serie estaba vacía y se quita');
      await db.close();
      await dir.delete(recursive: true);
    });
  });

  testWidgets('CSV genérico: columnas propuestas, configuración guardada y sin duplicados', (tester) async {
    late AppDatabase db;
    late Repository repo;
    late String jarId;
    await tester.runAsync(() async {
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      repo = Repository(db);
      jarId = await repo.ensureDefaultJar('es');
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    Future<void> open() async {
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          initialSettingsProvider.overrideWithValue(AppSettings(accent: 'green', theme: 'dark', locale: 'es', jarId: jarId)),
        ],
        child: MaterialApp(
          theme: buildTheme(Accent.all.first),
          locale: const Locale('es'),
          supportedLocales: const [Locale('es'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CsvImportPage(pickFile: () async => ('extracto.csv', bankCsv.codeUnits)),
        ),
      ));
      await tester.pump();
      await tapAndWait(tester, find.text('Elegir archivo .csv'), find.text('extracto.csv'));
    }

    await open();
    expect(find.text('Cargo (gasto)'), findsOneWidget);
    expect(find.text('Abono (ingreso)'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('3 movimientos listos'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('3 movimientos listos'), findsOneWidget);
    // Guardar la configuración con nombre.
    await tester.scrollUntilVisible(find.text('Guardar esta configuración'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Guardar esta configuración'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).last, 'Mi banco');
    await tapAndWait(tester, find.text('Guardar'), find.text('Configuración guardada'));
    expect(find.text('Configuración guardada'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Importar 3 movimientos'), 300, scrollable: find.byType(Scrollable).first);
    await tapAndWait(tester, find.text('Importar 3 movimientos'), find.text('Importación terminada'));
    expect(find.text('3 movimientos importados'), findsOneWidget);

    // La segunda vez reconoce el fichero y no repite nada.
    await open();
    expect(find.text('Usando la configuración «Mi banco»'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Importar 3 movimientos'), 300, scrollable: find.byType(Scrollable).first);
    await tapAndWait(tester, find.text('Importar 3 movimientos'), find.text('Importación terminada'));
    expect(find.text('0 movimientos importados'), findsOneWidget);
    expect(find.text('3 ya estaban apuntados y no se han repetido'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(() => db.close());
  });

  testWidgets('Monefy: revisar saldos al terminar (no trae el saldo inicial) y ver la fila que no se leyó', (tester) async {
    late AppDatabase db;
    late Repository repo;
    late String jarId;
    await tester.runAsync(() async {
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      repo = Repository(db);
      jarId = await repo.ensureDefaultJar('es');
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    // Arquia empezó con dinero en Monefy, pero el CSV solo trae los gastos: queda en negativo.
    const csv = 'date,account,category,amount,currency,converted amount,currency,description\n'
        '03/12/2026,Arquia,Food,-30.00,EUR,-30.00,EUR,Super\n'
        '02/12/2026,Arquia,Bills,-20.00,EUR,-20.00,EUR,Luz\n'
        ',Arquia,Bills,-5.00,EUR,-5.00,EUR,Sin fecha\n'
        '01/12/2026,Wise,Salary,100.00,EUR,100.00,EUR,\n';
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        initialSettingsProvider.overrideWithValue(AppSettings(accent: 'green', theme: 'dark', locale: 'es', jarId: jarId)),
      ],
      child: MaterialApp(
        theme: buildTheme(Accent.all.first),
        locale: const Locale('es'),
        supportedLocales: const [Locale('es'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CsvImportPage(app: 'monefy', pickFile: () async => ('monefy.csv', csv.codeUnits)),
      ),
    ));
    await tester.pump();
    await tapAndWait(tester, find.text('Elegir la copia o el .csv'), find.textContaining('Importar 3'));
    await tester.scrollUntilVisible(find.textContaining('Importar 3'), 300, scrollable: find.byType(Scrollable).first);
    await tapAndWait(tester, find.textContaining('Importar 3'), find.text('Revisa los saldos'));
    expect(find.textContaining('Línea 4:'), findsOneWidget, reason: 'se ve qué fila no se pudo leer');
    expect(find.text('-50,00 €'), findsOneWidget);
    expect(find.text('En negativo: ¿le falta el saldo inicial?'), findsOneWidget);
    // Escribir el saldo real de Arquia: la diferencia va al saldo inicial, en la fecha de su primer movimiento.
    await tester.scrollUntilVisible(find.text('Arquia'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Arquia'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).last, '48,72');
    await tapAndWait(tester, find.text('Guardar'), find.text('Saldo inicial ajustado'));
    expect(find.text('48,72 €'), findsOneWidget);
    final opening = (await tester.runAsync(() => (db.select(db.txns)..where((t) => t.kind.equals('opening'))).get()))!;
    expect(opening.map((t) => t.date), ['2026-12-02']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(() => db.close());
  });

  testWidgets('Monefy: la copia de seguridad se reconoce sola y trae los saldos iniciales', (tester) async {
    late AppDatabase db;
    late Repository repo;
    late String jarId;
    late List<int> bytes;
    late Directory dir;
    await tester.runAsync(() async {
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      repo = Repository(db);
      jarId = await repo.ensureDefaultJar('es');
      dir = await Directory.systemTemp.createTemp('monefy_ui');
      bytes = await fakeMonefyBackup(dir);
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        initialSettingsProvider.overrideWithValue(AppSettings(accent: 'green', theme: 'dark', locale: 'es', jarId: jarId)),
      ],
      child: MaterialApp(
        theme: buildTheme(Accent.all.first),
        locale: const Locale('es'),
        supportedLocales: const [Locale('es'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CsvImportPage(app: 'monefy', tempDir: dir, pickFile: () async => ('monefy_backup_2026_12_05', bytes)),
      ),
    ));
    await tester.pump();
    await tapAndWait(tester, find.text('Elegir la copia o el .csv'), find.text('Copia de seguridad de Monefy: con saldos iniciales'));
    await tester.scrollUntilVisible(find.textContaining('Importar 4'), 300, scrollable: find.byType(Scrollable).first);
    await tapAndWait(tester, find.textContaining('Importar 4'), find.text('Revisa los saldos'));
    await tester.scrollUntilVisible(find.text('Arquia'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('28,72 €'), findsOneWidget, reason: 'cuadra sin tocar nada: saldo inicial incluido');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
  });

  testWidgets('Bluecoins: con las filas ya hechas se puede importar (el botón no se queda apagado)', (tester) async {
    late AppDatabase db;
    late Repository repo;
    late String jarId;
    await tester.runAsync(() async {
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      repo = Repository(db);
      jarId = await repo.ensureDefaultJar('es');
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        initialSettingsProvider.overrideWithValue(AppSettings(accent: 'green', theme: 'dark', locale: 'es', jarId: jarId)),
      ],
      child: MaterialApp(
        theme: buildTheme(Accent.all.first),
        locale: const Locale('es'),
        supportedLocales: const [Locale('es'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: CsvImportPage(app: 'bluecoins', pickFile: () async => ('bluecoins.csv', bluecoinsCsv.codeUnits)),
      ),
    ));
    await tester.pump();
    await tapAndWait(tester, find.text('Elegir archivo .csv'), find.textContaining('Importar 4'));
    expect(find.text('Indica al menos qué columna es la fecha y cuál el importe.'), findsNothing);
    await tester.scrollUntilVisible(find.textContaining('Importar 4'), 300, scrollable: find.byType(Scrollable).first);
    await tapAndWait(tester, find.textContaining('Importar 4'), find.text('Revisa los saldos'));
    expect(find.text('3 movimientos importados y 1 transferencias'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.runAsync(() => db.close());
  });
}

/// Toca [target] con la E/S en tiempo real (fichero y SQLite no avanzan con el reloj simulado) y repinta hasta ver [until].
Future<void> tapAndWait(WidgetTester tester, Finder target, Finder until) async {
  await tester.runAsync(() async => tester.tap(target));
  for (var i = 0; i < 150 && until.evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}
