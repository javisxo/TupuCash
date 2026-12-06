import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/ids.dart';
import '../core/money.dart';
import '../data/db.dart';
import '../data/repository.dart';
import '../l10n/strings.dart';
import '../state/providers.dart';
import 'icons.dart';
import 'theme.dart';
import 'guide.dart';

/// Cuadrado redondeado con la inicial de la hucha.
class JarBadge extends StatelessWidget {
  final Jar jar;
  final double size;
  const JarBadge(this.jar, {super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    final acc = Accent.byKey(T.jarAccentKey(jar.color));
    final (bg, ink) = (acc.color, acc.ink);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(size * 0.33)),
      child: Text(jar.name.isEmpty ? '?' : jar.name.characters.first.toUpperCase(),
          style: T.tx(size * 0.45, FontWeight.w800, ink)),
    );
  }
}

/// Icono sobre fondo tonal del color de la categoría.
class TonalIcon extends StatelessWidget {
  final String icon;
  final Color color;
  final double size;
  final double radius;
  const TonalIcon(this.icon, this.color, {super.key, this.size = 40, this.radius = 14});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(radius)),
        child: Icon(iconFor(icon), color: color, size: size * 0.5, fill: 1),
      );
}

/// Tarjeta de superficie con esquinas grandes.
class Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Gradient? gradient;
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.radius = 28, this.gradient});

  @override
  Widget build(BuildContext context) => Material(
        // Material (no Container) para que los toques de las filas se vean.
        color: gradient == null ? T.surf1 : Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: gradient == null ? null : BoxDecoration(gradient: gradient),
          child: Padding(padding: padding, child: SizedBox(width: double.infinity, child: child)),
        ),
      );
}

class SectionLabel extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionLabel(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Row(children: [
          Expanded(child: Text(text, style: T.tx(13, FontWeight.w700, T.textDim))),
          ?trailing,
        ]),
      );
}

/// Botón redondo de icono de la cabecera.
class RoundIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  const RoundIconButton(this.icon, {super.key, required this.tooltip, this.onPressed});

  @override
  Widget build(BuildContext context) => IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        icon: Icon(icon, size: 20),
        style: IconButton.styleFrom(backgroundColor: T.surf1, foregroundColor: T.text, fixedSize: const Size(44, 44)),
      );
}

/// Fila de un movimiento en listas.
class TxnTile extends ConsumerWidget {
  final TxnView v;
  final VoidCallback? onTap;
  const TxnTile(this.v, {super.key, this.onTap});

  /// Unidades del movimiento (cripto, fondos) si las tiene: «+0,002 BTC».
  String? _units(WidgetRef ref, String locale) {
    final l = v.lines.where((l) => l.accountId != null && l.quantityMinor != null && l.assetId != null && l.quantityMinor != 0).firstOrNull;
    if (l == null) return null;
    final asset = ref.watch(assetsProvider).value?[l.assetId];
    if (asset == null) return null;
    final unit = unitLabelOf(asset) ?? S(locale).unitsShort;
    final n = l.quantityMinor! / _pow10i(asset.scale);
    var t = n.abs().toStringAsFixed(asset.scale.clamp(0, 8));
    if (t.contains('.')) t = t.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    if (locale != 'en') t = t.replaceAll('.', ',');
    return '${n < 0 ? '−' : '+'}$t $unit';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final locale = Localizations.localeOf(context).languageCode;
    final t = v.txn;
    final isTransfer = t.kind == 'transfer';
    const investGroups = {'investment', 'crypto'};
    // Dinero que entra en una cuenta de inversión/cripto: es una inversión, no una transferencia cualquiera.
    final isInvest = isTransfer && investGroups.contains(v.toAccount?.group);
    // Ajuste sobre una cuenta de inversión: actualización de su valor.
    final isReval = t.kind == 'adjustment' && {...investGroups, 'asset'}.contains(v.account?.group);
    final cat = v.category;
    final color = isInvest || isReval
        ? context.accent.color
        : isTransfer
            ? T.textDim
            : (cat == null ? T.textDim : T.categoryColor(cat.color));
    final icon = isInvest
        ? 'chart'
        : isReval
            ? 'trend'
            : isTransfer
                ? 'swap'
                : (t.kind == 'adjustment' ? 'tune' : t.kind == 'opening' ? 'flag' : cat?.icon ?? 'dots');

    final splitN = v.lines.where((l) => l.categoryId != null).length;
    final catName = switch (t.kind) {
      _ when isInvest => s.investment,
      _ when splitN > 1 => s.splitCategories(splitN),
      _ when isReval => s.revaluation,
      'transfer' => s.transfer,
      'adjustment' => s.adjustment,
      'opening' => s.opening,
      _ => cat == null ? '' : (v.parentCategory != null ? '${v.parentCategory!.name} › ${cat.name}' : cat.name),
    };
    final title = t.note.isNotEmpty ? t.note : (isTransfer || isReval || splitN > 1 ? catName : (cat?.name ?? catName));
    final sub = isTransfer
        ? '${t.note.isNotEmpty ? '$catName · ' : ''}${v.account?.name ?? ''} → ${v.toAccount?.name ?? ''}'
        : [if (t.note.isNotEmpty || v.parentCategory != null) catName, v.account?.name ?? ''].where((x) => x.isNotEmpty).join(' · ');

    final amount = v.displayMinor;
    final amountColor = isTransfer ? T.textDim : (amount > 0 ? T.income : T.text);
    final today = dateKey(DateTime.now());
    final planned = t.status == 'planned';
    final overdue = planned && t.date.compareTo(today) < 0;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          TonalIcon(icon, color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.tx(14, FontWeight.w700, T.text)),
              const SizedBox(height: 2),
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.tx(12, FontWeight.w500, T.textDim)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(
              isTransfer ? Money.format(amount, v.currency, locale: locale) : Money.format(amount, v.currency, locale: locale, signed: true),
              style: T.tx(15, FontWeight.w800, amountColor),
            ),
            if (_units(ref, locale) case final u?) Text(u, style: T.tx(12, FontWeight.w600, T.textDim)),
            if (planned) ...[
              const SizedBox(height: 3),
              _Badge(overdue ? s.overdue : s.planned, overdue ? T.expense : T.warning),
            ] else if (v.account?.reconcileEnabled == true && v.lines.any((l) => l.accountId == v.account!.id && l.cleared))
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(Icons.verified_rounded, size: 14, color: context.accent.color, semanticLabel: s.reconciled),
              ),
          ]),
        ]),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color color;
  const _Badge(this.text, this.color);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: BoxDecoration(
          border: Border.all(color: color.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(text, style: T.tx(11, FontWeight.w700, color)),
      );
}

/// Hoja inferior con una lista de opciones.
Future<V?> showOptionsSheet<V>(BuildContext context,
    {required String title, required List<({String label, String? sub, String? trailing, V value, bool selected})> options, String? guideId}) {
  return showModalBottomSheet<V>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 10), child: Text(title, style: T.tx(18, FontWeight.w800, T.text))),
          Flexible(
            child: GuideTarget(guideId ?? 'sheet.options', child: ListView(shrinkWrap: true, children: [
              for (final o in options)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Material(
                    color: o.selected ? T.surf3 : Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => Navigator.pop(ctx, o.value),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 56),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          child: Row(children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                Text(o.label, style: T.tx(15, FontWeight.w700, T.text)),
                                if (o.sub != null) Text(o.sub!, style: T.tx(12, FontWeight.w500, T.textDim)),
                              ]),
                            ),
                            if (o.trailing != null) Text(o.trailing!, style: T.tx(14, FontWeight.w600, T.textDim)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
            ])),
          ),
        ]),
      ),
    ),
  );
}

/// Diálogo con un campo de texto (nombres de cuentas, categorías, huchas).
Future<String?> askText(BuildContext context, {required String title, String initial = '', String? hint}) {
  final ctrl = TextEditingController(text: initial);
  final s = context.s;
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: T.surf2,
      title: Text(title, style: T.tx(18, FontWeight.w800, T.text)),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(s.save)),
      ],
    ),
  );
}

/// Pregunta dos veces antes de algo que no se puede deshacer. La segunda, con el botón en rojo.
Future<bool> confirmTwice(BuildContext context,
    {required String title, String? body, required String confirm, required String body2, required String confirm2}) async {
  final s = context.s;
  Future<bool> ask(String title, String? body, String ok, {bool danger = false}) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: T.surf2,
          title: Text(title, style: T.tx(18, FontWeight.w800, T.text)),
          content: body == null ? null : Text(body, style: T.tx(14, FontWeight.w500, T.textDim)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.cancel)),
            FilledButton(
              style: danger ? FilledButton.styleFrom(backgroundColor: T.expense, foregroundColor: T.onExpense) : null,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ok),
            ),
          ],
        ),
      ) ??
      false;
  if (!await ask(title, body, confirm)) return false;
  if (!context.mounted) return false;
  return ask(s.deleteQ2, body2, confirm2, danger: true);
}

/// Ingresos · Gastos · Balance de un periodo (en Presupuesto y, si se activa, en Hoy).
class SummaryPanel extends StatelessWidget {
  final int income;
  final int expense;
  final String currency;
  const SummaryPanel({super.key, required this.income, required this.expense, required this.currency});

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final locale = Localizations.localeOf(context).languageCode;
    Widget stat(String label, int v, Color color) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: T.tx(11, FontWeight.w500, T.textDim)),
            FittedBox(fit: BoxFit.scaleDown, child: Text(Money.formatShort(v, currency, locale: locale), style: T.tx(16, FontWeight.w800, color))),
          ]),
        );
    return Panel(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: Row(children: [
        stat(s.income, income, T.income),
        stat(s.expenses, expense, T.expense),
        stat(s.balance, income - expense, T.text),
      ]),
    );
  }
}

/// Tamaños de pantalla (Material): móvil < 600 ≤ tablet vertical < 840 ≤ tablet horizontal / escritorio.
abstract final class Breakpoints {
  static const double medium = 600;
  static const double expanded = 840;

  static bool isExpanded(BuildContext context) => MediaQuery.sizeOf(context).width >= expanded;
}

/// Centra [child] con un ancho máximo (en tablet el contenido no se estira de borde a borde).
class MaxWidth extends StatelessWidget {
  final double width;
  final Widget child;
  const MaxWidth({super.key, this.width = 760, required this.child});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: child),
      );
}

/// Ruta de página de la app: en pantallas anchas la página (con su barra) queda centrada con un ancho máximo
/// y el resto del fondo, del color de la app.
MaterialPageRoute<R> appPageRoute<R>({required WidgetBuilder builder, bool fullscreenDialog = false, double maxWidth = 760}) =>
    MaterialPageRoute<R>(
      fullscreenDialog: fullscreenDialog,
      builder: (c) => ColoredBox(color: T.bg, child: MaxWidth(width: maxWidth, child: builder(c))),
    );

/// Fila de colores de acento (Ajustes y color de cada hucha).
class AccentSwatches extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onSelect;
  const AccentSwatches({super.key, required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      for (final acc in Accent.all)
        Semantics(
          label: s.accentName(acc.key),
          selected: acc.key == selected,
          button: true,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => onSelect(acc.key),
            child: Container(
              width: 38,
              height: 38,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: acc.key == selected ? acc.color : Colors.transparent, width: 2),
              ),
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: acc.key == 'system' ? null : acc.color,
                  gradient: acc.key == 'system'
                      ? const SweepGradient(colors: [Color(0xFF8FD3C5), Color(0xFFB79CFF), Color(0xFFFFC56B), Color(0xFF8FD3C5)])
                      : null,
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// Elegir el color de una hucha (es su acento). Devuelve la clave o null si se cancela.
Future<String?> pickJarColor(BuildContext context, {required String title, required String initial}) {
  var sel = initial;
  final s = context.s;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        backgroundColor: T.surf2,
        title: Text(title, style: T.tx(18, FontWeight.w800, T.text)),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            AccentSwatches(selected: sel, onSelect: (v) => set(() => sel = v)),
            const SizedBox(height: 12),
            Text(s.jarColorHint, style: T.tx(12, FontWeight.w500, T.textDim)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, sel), child: Text(s.save)),
        ],
      ),
    ),
  );
}

/// Ojo para ocultar o mostrar los importes (modo privado).
class PrivacyButton extends ConsumerWidget {
  const PrivacyButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final on = ref.watch(settingsProvider.select((x) => x.privacy));
    return IconButton(
      tooltip: on ? s.showAmounts : s.hideAmounts,
      onPressed: () => ref.read(settingsProvider.notifier).setPrivacy(!on),
      icon: Icon(on ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 24),
    );
  }
}

int _pow10i(int n) {
  var v = 1;
  for (var i = 0; i < n; i++) {
    v *= 10;
  }
  return v;
}

/// Nombre corto de la unidad de un activo: «BTC» de «Bitcoin (BTC)», el símbolo si es corto o null.
String? unitLabelOf(Asset a) {
  final m = RegExp(r'\(([A-Z0-9]{2,6})\)\s*$').firstMatch(a.name);
  if (m != null) return m.group(1);
  final sym = a.symbol.startsWith('cg:') ? '' : a.symbol.split(RegExp(r'[.\-=]')).first;
  return sym.isNotEmpty && sym.length <= 6 ? sym.toUpperCase() : null;
}

