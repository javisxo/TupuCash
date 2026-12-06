import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:drift/drift.dart' show TableUpdate, TableUpdateQuery;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:material_ui/material_ui.dart';

import '../data/loans.dart';
import '../l10n/strings.dart';
import '../state/notifications.dart';
import '../state/providers.dart';
import '../state/widget_sync.dart';
import 'backup_page.dart' show autoBackupFor;
import 'balance.dart';
import 'budget.dart';
import 'more.dart';
import 'quick_entry.dart';
import 'reports.dart';
import 'theme.dart';
import 'guided_tours.dart';
import 'today.dart';
import 'widgets.dart';
import 'guide.dart';

/// Navegación inferior: Hoy · Saldo · Presupuesto · Informes · Más (el «+» está en Hoy).
class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});

  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> with WidgetsBindingObserver {
  int index = 0;
  StreamSubscription<Uri?>? _widgetClicks;
  StreamSubscription<Set<TableUpdate>>? _dataChanges;
  Timer? _remindDebounce;

  /// Copias automáticas que toquen (interna y externa), sin estorbar.
  void _autoBackup() {
    if (kIsWeb || !Platform.isAndroid) return;
    autoBackupFor(ref.read(repositoryProvider)).then((ab) => ab.runIfDue()).catchError((Object _) => (false, false));
  }

  /// Vuelve a programar los avisos (cuando cambian movimientos, programados, cuentas o los ajustes).
  void _reschedule() {
    _remindDebounce?.cancel();
    _remindDebounce = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      final lang = Localizations.localeOf(context).languageCode;
      Notifications.reschedule(ref.read(repositoryProvider), lang).catchError((Object _) => 0);
    });
  }

  @override
  void initState() {
    super.initState();
    // Widget de Android: el «+» abre la app con tupucash://quick (o tupucash://quick?cat=<id>).
    // Solo existe en Android (ni en web ni en los tests).
    if (!kIsWeb && Platform.isAndroid) {
      HomeWidget.initiallyLaunchedFromHomeWidget().then(_handleWidgetUri).catchError((Object _) {});
      _widgetClicks = HomeWidget.widgetClicked.listen(_handleWidgetUri, onError: (Object _) {});
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _syncWidgets();
      // Primera vez: la introducción guiada (el permiso de avisos se pide en uno de sus pasos, explicado).
      if (ref.read(showIntroProvider)) {
        await startFirstRunIntro(context, ref);
      } else {
        Notifications.askPermissionOnce(ref.read(repositoryProvider)).catchError((Object _) {});
        _checkUpdates();
      }
      _reschedule();
      _autoBackup();
    });
    final db = ref.read(repositoryProvider).db;
    _dataChanges = db.tableUpdates(TableUpdateQuery.onAllTables([db.txns, db.schedules, db.accounts, db.prefs])).listen((_) => _reschedule());
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Al volver a la app: generar programados e intereses que hayan vencido mientras tanto.
    if (state == AppLifecycleState.resumed) {
      ref.read(repositoryProvider).recurring.runAll().then((_) => ref.read(investmentsProvider).refreshAll()).catchError((Object _) {});
      ref.read(investmentsProvider).refreshRates().catchError((Object _) => 0);
      LoansRepo(ref.read(repositoryProvider)).sync().catchError((Object _) {});
      _autoBackup();
      _checkUpdates();
    }
  }

  /// Versión nueva (según la frecuencia elegida en Ajustes). Solo en Android (en los tests no hay red).
  void _checkUpdates() {
    if (kIsWeb || !Platform.isAndroid) return;
    ref.read(updateProvider.notifier).check().catchError((Object _) => false);
  }

  void _syncWidgets() {
    final st = ref.read(settingsProvider);
    WidgetSync.update(ref.read(repositoryProvider), jarId: st.jarId, accentKey: st.accent);
  }

  Future<void> _openQuick({EntryKind kind = EntryKind.expense, String? categoryId}) async {
    await QuickEntryPage.open(context, kind: kind, categoryId: categoryId);
    _syncWidgets();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _widgetClicks?.cancel();
    _dataChanges?.cancel();
    _remindDebounce?.cancel();
    super.dispose();
  }

  void _handleWidgetUri(Uri? uri) {
    if (uri == null || uri.host != 'quick' || !mounted) return;
    final kind = switch (uri.queryParameters['kind']) {
      'income' => EntryKind.income,
      'transfer' => EntryKind.transfer,
      _ => EntryKind.expense,
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openQuick(kind: kind, categoryId: uri.queryParameters['cat']);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final a = context.accent;
    ref.listen(settingsProvider, (prev, next) {
      if (prev?.jarId != next.jarId || prev?.accent != next.accent) _syncWidgets();
    });
    // Otras pantallas (los tutoriales) pueden pedir ir a una pestaña.
    ref.listen(shellTabProvider, (_, t) {
      if (t != index) setState(() => index = t);
    });
    final pages = [
      TodayPage(onAdded: _syncWidgets),
      const BalancePage(),
      const BudgetPage(),
      const ReportsPage(),
      const MorePage(),
    ];
    const icons = [Icons.today_rounded, Icons.account_balance_wallet_rounded, Icons.pie_chart_rounded, Icons.bar_chart_rounded, Icons.grid_view_rounded];
    final labels = [s.today_, s.balanceTab, s.budgetTab, s.reports, s.more];
    final overdue = ref.watch(overdueCountProvider).value ?? 0;
    // Modo sencillo: sin Informes.
    final simple = ref.watch(settingsProvider.select((x) => x.simple));
    final tabs = simple ? const [0, 1, 2, 4] : const [0, 1, 2, 3, 4];
    if (!tabs.contains(index)) index = 4;
    Widget item(int i, {required bool rail}) => Semantics(
          selected: i == index,
          button: true,
          label: labels[i],
          excludeSemantics: true,
          child: InkResponse(
            onTap: () {
              setState(() => index = i);
              ref.read(shellTabProvider.notifier).set(i);
            },
            radius: 40,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: rail ? 10 : 0),
              child: Column(mainAxisSize: rail ? MainAxisSize.min : MainAxisSize.max, mainAxisAlignment: MainAxisAlignment.center, children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 56,
                  height: 32,
                  decoration: BoxDecoration(color: i == index ? a.container : Colors.transparent, borderRadius: BorderRadius.circular(999)),
                  child: Badge(
                    isLabelVisible: i == 0 && overdue > 0,
                    label: Text('$overdue'),
                    backgroundColor: T.expense,
                    child: Icon(icons[i], size: 22, color: i == index ? a.light : T.textDim),
                  ),
                ),
                const SizedBox(height: 4),
                // Una sola línea: si no cabe, se reduce en vez de partirse.
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(labels[i], maxLines: 1,
                        style: T.tx(12, i == index ? FontWeight.w700 : FontWeight.w600, i == index ? T.text : T.textDim)),
                  ),
                ),
              ]),
            ),
          ),
        );
    // En tablet el contenido no se estira: cada pestaña con su ancho máximo, centrada.
    // Presupuesto, más ancho (caben más círculos por fila).
    final body = IndexedStack(index: index, children: [
      for (var i = 0; i < pages.length; i++) MaxWidth(width: i == 2 ? 1040 : 760, child: pages[i]),
    ]);
    final size = MediaQuery.sizeOf(context);
    // «+» para apuntar: flotante abajo (al alcance del pulgar), solo en Hoy (en las demás taparía información).
    final fab = index == 0
        ? GuideTarget('fab', child: FloatingActionButton(
            heroTag: 'add',
            tooltip: s.addMovement,
            backgroundColor: a.color,
            foregroundColor: a.ink,
            elevation: 3,
            shape: const CircleBorder(),
            onPressed: _openQuick,
            child: const Icon(Icons.add_rounded, size: 30),
          ))
        : null;
    // Navegación lateral: tablet en horizontal o móvil apaisado (la barra inferior quitaría demasiada altura).
    if (Breakpoints.isExpanded(context) || (size.width > size.height && size.height < 520)) {
      // Tablet en horizontal / escritorio: navegación lateral.
      return Scaffold(
        body: Row(children: [
          Material(
            color: T.surf1,
            child: SafeArea(
              right: false,
              child: SizedBox(
                width: 96,
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [for (final i in tabs) GuideTarget('tab$i', child: item(i, rail: true))]),
              ),
            ),
          ),
          Expanded(child: body),
        ]),
        floatingActionButton: fab,
      );
    }
    return Scaffold(
      body: body,
      floatingActionButton: fab,
      bottomNavigationBar: Material(
        color: T.surf1,
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 76,
            child: Row(children: [for (final i in tabs) Expanded(child: GuideTarget('tab$i', child: item(i, rail: false)))]),
          ),
        ),
      ),
    );
  }
}
