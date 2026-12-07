import 'dart:async';

import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tupucash/data/db.dart';
import 'package:tupucash/data/repository.dart';
import 'package:tupucash/state/providers.dart';
import 'package:tupucash/ui/lock.dart';
import 'package:tupucash/ui/theme.dart';

/// Una base de datos que deja de responder (lo que se sospecha que pasó en un móvil tras un rato en segundo plano).
class HangingRepo extends Repository {
  bool hang = false;
  HangingRepo(super.db);
  @override
  Future<Map<String, String>> readPrefs() => hang ? Completer<Map<String, String>>().future : super.readPrefs();
}

void main() {
  setUpAll(() async {
    await (FontLoader('PlusJakartaSans')..addFont(rootBundle.load('assets/fonts/PlusJakartaSans.ttf'))).load();
  });

  testWidgets('si la base no responde, el bloqueo avisa y deja reintentar en vez de quedarse mudo', (tester) async {
    late HangingRepo repo;
    await tester.runAsync(() async {
      repo = HangingRepo(AppDatabase(DatabaseConnection(NativeDatabase.memory(), closeStreamsSynchronously: true)));
      await AppLock.setPin(repo, '1234');
    });
    repo.hang = true;
    var unlocked = false;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repo),
        initialSettingsProvider.overrideWithValue(const AppSettings(accent: 'green', theme: 'dark', locale: 'es', jarId: 'j', lock: true)),
      ],
      child: MaterialApp(
        theme: buildTheme(Accent.byKey('green')),
        locale: const Locale('es'),
        supportedLocales: const [Locale('es'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: LockScreen(onUnlocked: () => unlocked = true),
      ),
    ));
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('No se ha podido comprobar el PIN. Vuelve a intentarlo.'), findsOneWidget, reason: 'avisa, no se queda mudo');
    for (final d in ['1', '2', '3', '4']) {
      await tester.tap(find.text(d));
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 7));
    expect(unlocked, isFalse);
    expect(find.text('Reintentar'), findsOneWidget);
    // La base vuelve a responder: «Reintentar» y el PIN correcto entran.
    repo.hang = false;
    await tester.tap(find.text('Reintentar'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    for (final d in ['1', '2', '3', '4']) {
      await tester.tap(find.text(d));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(unlocked, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => repo.db.close());
  });
}
