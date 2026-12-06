import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../data/repository.dart';
import '../ui/theme.dart';

/// Envía a los widgets de Android las categorías favoritas y el color de acento.
/// Se llama al arrancar, al guardar un movimiento y al cambiar de hucha o de acento.
class WidgetSync {
  static Future<void> update(Repository repo, {required String jarId, required String accentKey}) async {
    if (defaultTargetPlatform != TargetPlatform.android || kIsWeb) return;
    try {
      final accent = Accent.byKey(accentKey);
      String hex(Color c) => '#${c.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
      await HomeWidget.saveWidgetData<String>('accent', hex(accent.color));
      await HomeWidget.saveWidgetData<String>('accentInk', hex(accent.ink));

      final cats = {for (final c in await repo.watchCategories(jarId).first) c.id: c};
      var favIds = await repo.recentCategoryIds(jarId, 'expense', limit: 3);
      if (favIds.length < 3) {
        final tops = cats.values.where((c) => c.kind == 'expense' && c.parentId == null).map((c) => c.id);
        favIds = {...favIds, ...tops}.take(3).toList();
      }
      for (var i = 0; i < 3; i++) {
        final c = i < favIds.length ? cats[favIds[i]] : null;
        await HomeWidget.saveWidgetData<String>('fav${i}_id', c?.id);
        await HomeWidget.saveWidgetData<String>('fav${i}_name', c?.name);
      }
      await HomeWidget.updateWidget(qualifiedAndroidName: 'com.tupucash.app.QuickAddWidget');
      await HomeWidget.updateWidget(qualifiedAndroidName: 'com.tupucash.app.FavoritesWidget');
    } catch (e) {
      debugPrint('WidgetSync: $e');
    }
  }
}
