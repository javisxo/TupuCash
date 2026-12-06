import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/ids.dart';
import '../core/money.dart';
import '../data/repository.dart';
import '../l10n/strings.dart';
import '../state/providers.dart';
import 'quick_entry.dart';
import 'theme.dart';
import 'today.dart' show daySum;
import 'txn_actions.dart';
import 'widgets.dart';

/// Calendario del mes con los movimientos: puntos en los días con movimientos, lista debajo,
/// flechas o deslizar para cambiar de mes, tocar un día para ver solo ese día.
class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({super.key});

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage> {
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime? selected;
  int _dir = 1; // sentido del último cambio de mes (para la animación)

  void _shift(int d) => setState(() {
    _dir = d;
    month = DateTime(month.year, month.month + d);
    selected = null;
  });

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final a = context.accent;
    final locale = Localizations.localeOf(context).languageCode;
    final jar = ref.watch(currentJarProvider);
    final first = DateTime(month.year, month.month, 1);
    final last = DateTime(month.year, month.month + 1, 0);
    final list = ref.watch(rangeTxnsProvider((dateKey(first), dateKey(last)))).value ?? const <TxnView>[];
    final cur = jar?.baseCurrency ?? 'EUR';

    final byDay = <String, List<TxnView>>{};
    for (final v in list) {
      byDay.putIfAbsent(v.txn.date, () => []).add(v);
    }
    final today = dateKey(DateTime.now());
    final selKey = selected == null ? null : dateKey(selected!);
    final shown = selKey == null ? list : (byDay[selKey] ?? const <TxnView>[]);
    final groups = <String, List<TxnView>>{};
    for (final v in shown) {
      groups.putIfAbsent(v.txn.date, () => []).add(v);
    }

    // Rejilla lunes–domingo con los días del mes anterior/siguiente para completar semanas.
    final lead = (first.weekday + 6) % 7;
    final cells = <DateTime>[for (var i = lead; i > 0; i--) addDays(first, -i), for (var d = 1; d <= last.day; d++) DateTime(month.year, month.month, d)];
    while (cells.length % 7 != 0) {
      cells.add(addDays(cells.last, 1));
    }
    final weekdays = MaterialLocalizations.of(context).narrowWeekdays;
    final order = [1, 2, 3, 4, 5, 6, 0]; // lunes primero

    final weekdayRow = Row(
      children: [
        for (final i in order)
          Expanded(
            child: Center(child: Text(weekdays[i], style: T.tx(13, FontWeight.w700, i == 0 || i == 6 ? T.textFaint : T.textDim))),
          ),
      ],
    );
    final grid = GridView.count(
      crossAxisCount: 7,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 0.95,
      children: [
        for (final d in cells)
          () {
            final key = dateKey(d);
            final inMonth = d.month == month.month;
            final items = byDay[key] ?? const [];
            final isSel = key == selKey;
            final isToday = key == today;
            final planned = items.isNotEmpty && items.every((v) => v.txn.status == 'planned');
            final weekend = d.weekday >= DateTime.saturday;
            // Cada día es una «tecla»: algo más clara que el fondo; el fin de semana, con un tinte del acento.
            final keyColor = !inMonth
                ? T.surf1.withValues(alpha: 0.45)
                : isSel
                ? Color.alphaBlend(a.color.withValues(alpha: 0.34), T.surf1) // más fuerte que el tinte del finde
                : weekend
                ? Color.alphaBlend(a.color.withValues(alpha: 0.10), T.surf1)
                : T.surf1;
            return Semantics(
              button: true,
              selected: isSel,
              label: '${d.day}${items.isEmpty ? '' : ', ${items.length}'}',
              excludeSemantics: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: inMonth ? () => setState(() => selected = isSel ? null : d) : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  margin: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: keyColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSel ? a.color : (isToday ? T.textDim : Colors.white.withValues(alpha: inMonth ? 0.04 : 0)),
                      width: isSel || isToday ? 2 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '${d.day}',
                        style: T.tx(
                          16,
                          isToday ? FontWeight.w800 : FontWeight.w600,
                          !inMonth ? T.textFaint.withValues(alpha: 0.5) : (isSel ? a.light : T.text),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: items.isEmpty || !inMonth || planned ? Colors.transparent : a.color,
                          border: planned && inMonth ? Border.all(color: a.color, width: 1.2) : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }(),
      ],
    );
    final listItems = <Widget>[
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Center(
            child: Text(selKey == null ? s.noMovements : s.nothingDay, textAlign: TextAlign.center, style: T.tx(14, FontWeight.w500, T.textDim)),
          ),
        )
      else
        for (final e in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
            child: Row(
              children: [
                Expanded(child: Text(s.dayLabel(parseDateKey(e.key), DateTime.now()), style: T.tx(13, FontWeight.w700, T.textDim))),
                Text(Money.format(daySum(e.value), cur, locale: locale, signed: true), style: T.tx(13, FontWeight.w600, T.textDim)),
              ],
            ),
          ),
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 4),
            radius: 24,
            child: Column(children: [for (final v in e.value) SwipeableTxnTile(v)]),
          ),
        ],
    ];
    // Cambio de mes animado: el mes que entra llega desde el lado hacia el que se ha deslizado.
    Widget animated(Widget child) => ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
        transitionBuilder: (child, anim) {
          final incoming = child.key == ValueKey(month);
          final from = Offset(incoming ? _dir * 0.35 : -_dir * 0.35, 0);
          return FadeTransition(
            opacity: anim,
            child: SlideTransition(
              position: Tween(begin: from, end: Offset.zero).animate(anim),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(key: ValueKey(month), child: child),
      ),
    );
    void onSwipe(DragEndDetails d) {
      final v = d.primaryVelocity ?? 0;
      if (v.abs() > 300) _shift(v < 0 ? 1 : -1);
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: T.bg,
        centerTitle: true,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(onPressed: () => _shift(-1), tooltip: s.prevMonth, icon: const Icon(Icons.chevron_left_rounded)),
            Text(s.monthYear(month), style: T.tx(18, FontWeight.w800, T.text)),
            IconButton(onPressed: () => _shift(1), tooltip: s.nextMonth, icon: const Icon(Icons.chevron_right_rounded)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: s.addMovement,
            icon: const Icon(Icons.add_rounded),
            onPressed: () => QuickEntryPage.open(context, date: selected),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (ctx, c) {
          if (c.maxWidth >= Breakpoints.expanded) {
            // Tablet en horizontal: el mes a la izquierda y sus movimientos a la derecha.
            final gridWidth = (c.maxWidth * 0.48).clamp(360.0, 560.0);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: gridWidth,
                  child: GestureDetector(
                    onHorizontalDragEnd: onSwipe,
                    child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [weekdayRow, const SizedBox(height: 6), animated(grid)]),
                  ),
                ),
                VerticalDivider(width: 1, color: T.surf3),
                Expanded(
                  child: animated(ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: listItems)),
                ),
              ],
            );
          }
          // Móvil y tablet en vertical: el mes arriba (con un ancho máximo, para que las celdas no sean enormes) y la lista debajo.
          return GestureDetector(
            onHorizontalDragEnd: onSwipe,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
              children: [
                MaxWidth(width: 560, child: weekdayRow),
                const SizedBox(height: 6),
                animated(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MaxWidth(width: 560, child: grid),
                      const SizedBox(height: 8),
                      ...listItems,
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
