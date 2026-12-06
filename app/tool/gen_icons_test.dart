// Genera los iconos de la app a partir del logo (moneda en dos tonos con «T» recortada, diseño n.º 30).
// Uso: flutter test tool/gen_icons_test.dart   (no forma parte de la batería de tests normal)
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

const bg = ui.Color(0xFF161A20);
const mint = ui.Color(0xFF5BD6A0);
const mintDark = ui.Color(0xFF3FBF89);

/// Pinta el logo en un lienzo de 512×512 unidades.
/// [monochrome]: solo la silueta en blanco (iconos temáticos de Android 13+).
void paintCoin(ui.Canvas c, {bool monochrome = false}) {
  final circle = ui.Path()..addOval(ui.Rect.fromCircle(center: const ui.Offset(256, 256), radius: 176));
  c.saveLayer(const ui.Rect.fromLTWH(0, 0, 512, 512), ui.Paint());
  c.save();
  c.clipPath(circle);
  c.drawRect(const ui.Rect.fromLTWH(0, 0, 512, 512), ui.Paint()..color = monochrome ? const ui.Color(0xFFFFFFFF) : mint);
  if (!monochrome) {
    c.drawPath(ui.Path()..moveTo(512, 0)..lineTo(512, 512)..lineTo(0, 512)..close(), ui.Paint()..color = mintDark);
  }
  c.restore();
  // La «T» recortada (trazos de 46 con extremos redondeados).
  final cut = ui.Paint()
    ..blendMode = ui.BlendMode.clear
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 46
    ..strokeCap = ui.StrokeCap.round;
  c.drawLine(const ui.Offset(190, 210), const ui.Offset(322, 210), cut);
  c.drawLine(const ui.Offset(256, 210), const ui.Offset(256, 326), cut);
  c.restore();
}

Future<void> render(String path, int px, void Function(ui.Canvas) draw) async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.scale(px / 512);
  draw(c);
  final img = await rec.endRecording().toImage(px, px);
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(png!.buffer.asUint8List());
}

/// Icono clásico: cuadrado redondeado oscuro + moneda.
void legacy(ui.Canvas c) {
  c.drawRRect(ui.RRect.fromRectAndRadius(const ui.Rect.fromLTWH(0, 0, 512, 512), const ui.Radius.circular(115)),
      ui.Paint()..color = bg);
  paintCoin(c);
}

/// Primer plano del icono adaptativo: lienzo de 108 dp donde el logo ocupa los 72 dp centrales.
void adaptive(ui.Canvas c, {bool monochrome = false}) {
  const k = 72 / 108;
  c.translate(256 * (1 - k), 256 * (1 - k));
  c.scale(k);
  paintCoin(c, monochrome: monochrome);
}

void main() {
  test('generar iconos', () async {
    await TestWidgetsFlutterBinding.ensureInitialized().runAsync(() async {
      const res = 'android/app/src/main/res';
      const legacySizes = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192};
      for (final e in legacySizes.entries) {
        await render('$res/mipmap-${e.key}/ic_launcher.png', e.value, legacy);
        final fg = (e.value * 108 / 48).round();
        await render('$res/mipmap-${e.key}/ic_launcher_foreground.png', fg, adaptive);
        await render('$res/mipmap-${e.key}/ic_launcher_monochrome.png', fg, (c) => adaptive(c, monochrome: true));
      }
      await render('../docs/brand/logo-512.png', 512, legacy);
      await render('../docs/brand/logo-coin-1024.png', 1024, paintCoin);
    });
  });
}
