import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tupucash/state/sync_provider.dart';
import 'package:tupucash/sync/background.dart';
import 'package:tupucash/sync/sync_engine.dart';
import 'package:tupucash/ui/sync_page.dart';
import 'package:tupucash/ui/theme.dart';

/// Sincronización conectada, sin servidor de verdad: solo apunta lo que se guarda.
class FakeSync extends SyncController {
  final saved = <String>[];
  @override
  SyncStatus build() => SyncStatus(
        session: SyncSession(
          url: 'https://firefly.pvz.lan:8443',
          pin: List.filled(32, 'AB').join(':'),
          more: [ServerAddress('https://10.8.0.1:8443', List.filled(32, 'AB').join(':'))],
          token: 't',
          userId: 'u',
          username: 'pvz',
          deviceId: '0123456789abcdef',
        ),
        lastSync: DateTime.now(),
      );
  @override
  Future<void> setBackground(BgSync mode) async {
    saved.add('bg:${mode.name}');
    state = state.copyWith(background: mode);
  }

  @override
  Future<void> setAddresses(List<ServerAddress> list) async {
    saved.add('addr:${list.map((a) => Uri.parse(a.url).host).join(',')}');
    state = state.copyWith(session: state.session!.withAddresses(list));
  }
}

void main() {
  final shotsDir = Platform.environment['SHOTS_DIR'];
  setUpAll(() async {
    await (FontLoader('PlusJakartaSans')..addFont(rootBundle.load('assets/fonts/PlusJakartaSans.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  const sizes = [
    ('movil-estrecho', 360.0, 760.0, 3.0, 1.3),
    ('movil', 411.0, 891.0, 2.625, 1.0),
    ('tablet', 800.0, 1280.0, 2.0, 1.0),
  ];
  for (final (name, w, h, dpr, text) in sizes) {
    testWidgets('opciones de sincronización: plegadas, se guardan y avisan al salir sin guardar ($name)', (tester) async {
      tester.view.physicalSize = Size(w * dpr, h * dpr);
      tester.view.devicePixelRatio = dpr;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      final fake = FakeSync();
      const key = ValueKey('shot');
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: ProviderScope(
          overrides: [syncProvider.overrideWith(() => fake)],
          child: MaterialApp(
            theme: buildTheme(Accent.byKey('green')),
            locale: const Locale('es'),
            supportedLocales: const [Locale('es'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: TextButton(onPressed: () => Navigator.push(ctx, MaterialPageRoute<void>(builder: (_) => const SyncPage())), child: const Text('abrir')),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      Future<void> shot(String what) async {
        if (shotsDir == null) return;
        final b = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
        await tester.runAsync(() async {
          final img = await b.toImage(pixelRatio: 1);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$shotsDir/sync-$name-$what.png')
            ..createSync(recursive: true)
            ..writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      // Plegadas: no se ve «Con la app cerrada» hasta desplegar.
      expect(find.text('Con la app cerrada'), findsNothing);
      await tester.ensureVisible(find.text('Opciones de sincronización'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Opciones de sincronización'));
      await tester.pumpAndSettle();
      expect(find.text('Con la app cerrada'), findsOneWidget);
      expect(find.text('firefly.pvz.lan:8443'), findsOneWidget);
      expect(find.text('10.8.0.1:8443'), findsOneWidget);
      await shot('desplegadas');

      // Cambiar y salir sin guardar: pregunta; «Descartar» sale sin guardar.
      await tester.ensureVisible(find.text('Sincronizar cada hora'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sincronizar cada hora'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('¿Guardar los cambios?'), findsOneWidget);
      await shot('aviso');
      await tester.tap(find.text('Descartar').last);
      await tester.pumpAndSettle();
      expect(find.text('abrir'), findsOneWidget);
      expect(fake.saved, isEmpty);

      // Otra vez: subir la segunda dirección (prioridad) y guardar con el botón.
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Opciones de sincronización'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Opciones de sincronización'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Subir').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Subir').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Guardar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      expect(fake.saved, ['addr:10.8.0.1,firefly.pvz.lan']);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('abrir'), findsOneWidget, reason: 'guardado: sale sin preguntar');
    });
  }
}
