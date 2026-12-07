import 'package:drift/drift.dart' show DatabaseConnection;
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
import 'package:tupucash/ui/options_search.dart';

void main() {
  test('buscar sin tildes ni mayúsculas', () {
    expect(foldText('Sincronización'), 'sincronizacion');
    expect(foldText('AÑO'), 'ano');
  });

  testWidgets('la lupa de Más encuentra «tema» y lleva a Apariencia en Ajustes', (tester) async {
    await (FontLoader('PlusJakartaSans')..addFont(rootBundle.load('assets/fonts/PlusJakartaSans.ttf'))).load();
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    late AppDatabase db;
    late String jar;
    await tester.runAsync(() async {
      db = AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true));
      jar = await Repository(db).ensureDefaultJar('es');
    });
    resetGuideTargets();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(Repository(db)),
        initialSettingsProvider.overrideWithValue(AppSettings(accent: 'green', theme: 'dark', locale: 'es', jarId: jar)),
      ],
      child: const TupuCashApp(),
    ));
    Future<void> step([int n = 10]) async {
      for (var i = 0; i < n; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await step();
    await tester.tap(find.text('Más').last);
    await step();
    await tester.tap(find.byTooltip('Buscar opciones'));
    await step();
    await tester.enterText(find.byType(TextField).last, 'tema');
    await step(3);
    expect(find.text('Apariencia'), findsOneWidget);
    expect(find.text('Copias'), findsNothing);
    await tester.enterText(find.byType(TextField).last, 'pin');
    await step(3);
    expect(find.text('Seguridad'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'sincronizacion');
    await step(3);
    expect(find.text('Sincronizar'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Tema oscuro');
    await step(3);
    await tester.tap(find.text('Apariencia'));
    await step(25);
    expect(find.text('Ajustes'), findsWidgets);
    expect(find.text('Color de acento'), findsOneWidget, reason: 'abre Ajustes y baja hasta Apariencia');
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => db.close());
  });
}
