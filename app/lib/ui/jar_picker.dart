import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/db.dart';
import '../l10n/strings.dart';
import '../state/providers.dart';
import 'theme.dart';
import 'widgets.dart';

/// Selector compacto de hucha: el distintivo con la inicial y, al lado, el nombre. El nombre se ve al entrar en la
/// pestaña ([tab]), al cambiar de hucha o al tocar el distintivo; a los pocos segundos se recoge hacia la izquierda.
/// Con el nombre a la vista, tocarlo abre la lista de huchas.
class JarChip extends ConsumerStatefulWidget {
  final double maxWidth;
  final int tab;
  const JarChip({super.key, this.maxWidth = 200, this.tab = 0});

  @override
  ConsumerState<JarChip> createState() => _JarChipState();
}

class _JarChipState extends ConsumerState<JarChip> with TickerProviderStateMixin {
  /// 1 = nombre desplegado, 0 = solo el distintivo.
  late final open = AnimationController(vsync: this, duration: const Duration(milliseconds: 420), value: 1);
  /// Cuánto se queda a la vista antes de recogerse (un controlador, no un Timer: se para solo al cerrar la pantalla).
  late final hold = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200));
  late final curve = CurvedAnimation(parent: open, curve: Curves.easeInOutCubic);
  bool picking = false;

  @override
  void initState() {
    super.initState();
    hold.addStatusListener((st) {
      if (st == AnimationStatus.completed && !picking && mounted) open.reverse();
    });
    _show();
  }

  void _show() {
    open.forward();
    hold.forward(from: 0);
  }

  @override
  void dispose() {
    curve.dispose();
    open.dispose();
    hold.dispose();
    super.dispose();
  }

  Future<void> _tap() async {
    if (open.value < 0.5) return _show();
    picking = true;
    hold.stop();
    await showJarPicker(context, ref);
    picking = false;
    if (mounted) _show();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(shellTabProvider, (_, t) {
      if (t == widget.tab) _show();
    });
    ref.listen(currentJarIdProvider, (prev, next) {
      if (prev != next) _show();
    });
    final jar = ref.watch(currentJarProvider);
    if (jar == null) return const SizedBox.shrink();
    return Tooltip(
      message: context.s.changeJar,
      child: Material(
        color: T.surf1,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: _tap,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              JarBadge(jar, size: 28),
              SizeTransition(
                sizeFactor: curve,
                axis: Axis.horizontal,
                alignment: AlignmentDirectional.centerStart,
                child: FadeTransition(
                  opacity: curve,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8, right: 6),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: widget.maxWidth),
                        child: Text(jar.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.tx(14, FontWeight.w700, T.text)),
                      ),
                      Icon(Icons.expand_more_rounded, size: 18, color: T.textDim),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

Future<void> showJarPicker(BuildContext context, WidgetRef ref) async {
  final s = context.s;
  final jars = ref.read(jarsProvider).value ?? const <Jar>[];
  final current = ref.read(currentJarIdProvider);
  final r = await showOptionsSheet<String>(context, title: s.yourJars, guideId: 'jars.list', options: [
    for (final j in jars) (label: j.name, sub: null, trailing: null, value: j.id, selected: j.id == current),
    (label: '+ ${s.newJar}', sub: null, trailing: null, value: '__new__', selected: false),
    (label: s.manageJars, sub: null, trailing: '›', value: '__manage__', selected: false),
  ]);
  if (r == null || !context.mounted) return;
  if (r == '__new__') {
    await createJarFlow(context, ref);
  } else if (r == '__manage__') {
    await Navigator.push(context, appPageRoute(builder: (_) => const JarsPage()));
  } else {
    await ref.read(settingsProvider.notifier).setJar(r);
  }
}

/// Pide el nombre, crea la hucha (con cuentas y categorías genéricas) y la pone en uso.
Future<void> createJarFlow(BuildContext context, WidgetRef ref) async {
  final s = context.s;
  final jars = ref.read(jarsProvider).value ?? const <Jar>[];
  final name = await askText(context, title: s.newJar, hint: s.jarName);
  if (name == null || name.isEmpty || !context.mounted) return;
  final locale = Localizations.localeOf(context).languageCode;
  // Color: por defecto, el primero que no use otra hucha.
  final used = {for (final j in jars) j.color % T.jarAccentKeys.length};
  final free = List.generate(T.jarAccentKeys.length - 1, (i) => i).firstWhere((i) => !used.contains(i), orElse: () => jars.length % 6);
  if (!context.mounted) return;
  final key = await pickJarColor(context, title: s.jarColor, initial: T.jarAccentKey(free));
  if (key == null) return;
  final id = await ref.read(repositoryProvider).createJar(name, locale: locale, color: T.jarAccentKeys.indexOf(key));
  await ref.read(settingsProvider.notifier).setJar(id);
}

/// Borrar una hucha con doble confirmación. Si era la única, se crea otra vacía para seguir usando la app.
Future<bool> deleteJarConfirmed(BuildContext context, WidgetRef ref, Jar jar) async {
  final s = context.s;
  final jars = ref.read(jarsProvider).value ?? const <Jar>[];
  final others = jars.where((j) => j.id != jar.id).toList();
  final ok = await confirmTwice(context,
      title: s.deleteJarQ1(jar.name),
      body: others.isEmpty ? '${s.deleteJarQ2}\n\n${s.deleteJarLast}' : s.deleteJarQ2,
      confirm: s.delete,
      body2: s.cantUndo,
      confirm2: s.yesDelete);
  if (!ok || !context.mounted) return false;
  final repo = ref.read(repositoryProvider);
  final settings = ref.read(settingsProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  final locale = Localizations.localeOf(context).languageCode;
  // Primero se cambia a otra hucha (o a una nueva) y después se borra, para que la app nunca se quede sin hucha.
  if (ref.read(currentJarIdProvider) == jar.id || others.isEmpty) {
    // La que se crea al borrar la única: la de siempre, en verde (el color por defecto).
    final next = others.isNotEmpty ? others.first.id : await repo.createJar('Personal', locale: locale, color: 0);
    await settings.setJar(next);
  }
  await repo.deleteJar(jar.id);
  messenger.showSnackBar(SnackBar(content: Text(s.jarDeleted)));
  return true;
}

/// Lista de huchas: usar, renombrar, borrar y crear.
class JarsPage extends ConsumerWidget {
  const JarsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final jars = ref.watch(jarsProvider).value ?? const <Jar>[];
    final current = ref.watch(currentJarIdProvider);
    final repo = ref.read(repositoryProvider);

    Future<void> options(Jar j) async {
      final r = await showOptionsSheet<String>(context, title: j.name, options: [
        if (j.id != current) (label: s.useJar, sub: null, trailing: null, value: 'use', selected: false),
        (label: s.rename, sub: null, trailing: null, value: 'rename', selected: false),
        (label: s.jarColor, sub: null, trailing: null, value: 'color', selected: false),
        (label: s.deleteJar, sub: null, trailing: null, value: 'delete', selected: false),
      ]);
      if (!context.mounted) return;
      switch (r) {
        case 'use':
          await ref.read(settingsProvider.notifier).setJar(j.id);
        case 'rename':
          final name = await askText(context, title: s.rename, initial: j.name);
          if (name != null && name.isNotEmpty) await repo.renameJar(j.id, name);
        case 'color':
          final key = await pickJarColor(context, title: s.jarColor, initial: T.jarAccentKey(j.color));
          if (key == null) break;
          if (j.id == current) {
            await ref.read(settingsProvider.notifier).setAccent(key);
          } else {
            await repo.setJarColor(j.id, T.jarAccentKeys.indexOf(key));
          }
        case 'delete':
          await deleteJarConfirmed(context, ref, j);
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(s.jars, style: T.tx(20, FontWeight.w800, T.text)), backgroundColor: T.bg),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        Panel(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(children: [
            for (final j in jars)
              ListTile(
                minTileHeight: 60,
                leading: JarBadge(j),
                title: Text(j.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.tx(15, FontWeight.w700, T.text)),
                subtitle: j.id == current ? Text(s.inUse, style: T.tx(12, FontWeight.w600, context.accent.color)) : null,
                trailing: IconButton(
                  tooltip: '${s.deleteJar} ${j.name}',
                  icon: Icon(Icons.delete_outline_rounded, color: T.textDim),
                  onPressed: () => deleteJarConfirmed(context, ref, j),
                ),
                onTap: () => options(j),
              ),
            ListTile(
              minTileHeight: 56,
              leading: Icon(Icons.add_rounded, color: T.textDim),
              title: Text(s.newJar, style: T.tx(15, FontWeight.w700, context.accent.color)),
              onTap: () => createJarFlow(context, ref),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Tras importar en una hucha nueva: si la que estabas usando está vacía, se borra y se pasa a la nueva
/// (para no ir acumulando huchas sin nada). Devuelve el nombre de la hucha quitada, o null.
Future<String?> replaceEmptyJar(WidgetRef ref, String newJarId) async {
  final repo = ref.read(repositoryProvider);
  final current = ref.read(currentJarIdProvider);
  if (current == newJarId) return null;
  final old = await (repo.db.select(repo.db.jars)..where((j) => j.id.equals(current) & j.deletedAt.isNull())).getSingleOrNull();
  if (old == null || !await repo.isJarEmpty(current)) return null;
  await ref.read(settingsProvider.notifier).setJar(newJarId);
  await repo.deleteJar(current);
  return old.name;
}
