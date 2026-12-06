import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/calc.dart';
import '../core/ids.dart';
import '../core/money.dart';
import '../data/db.dart';
import '../data/debts.dart';
import '../data/investments.dart';
import '../data/txn_extras.dart';
import '../data/repository.dart';
import '../l10n/strings.dart';
import '../state/providers.dart';
import 'categories.dart';
import 'entry_details.dart';
import 'icons.dart';
import 'schedules.dart';
import 'theme.dart';
import 'widgets.dart';
import 'balance.dart' show accountColor, showAccountPicker;
import 'crypto_setup.dart';
import 'guide.dart';

enum EntryKind { expense, income, transfer }

enum _Step { cats, sub, amount }

/// Entrada rápida (SPEC §4): categoría primero → (subcategoría) → importe → guardar.
class QuickEntryPage extends ConsumerStatefulWidget {
  final EntryKind initialKind;
  final String? initialCategoryId;
  final EntryDraft? draft;
  final DateTime? initialDate;

  /// Desde Programados: al llegar al importe se abre directamente la elección de «Repetir».
  final bool startRepeating;
  const QuickEntryPage(
      {super.key, this.initialKind = EntryKind.expense, this.initialCategoryId, this.draft, this.initialDate, this.startRepeating = false});

  static Future<void> open(BuildContext context,
      {EntryKind kind = EntryKind.expense, String? categoryId, EntryDraft? draft, DateTime? date, bool startRepeating = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    final undo = context.s.undo;
    final result = await Navigator.of(context).push<(String, Repository, String, String?, bool)>(
      appPageRoute(
        builder: (_) => QuickEntryPage(
            initialKind: draft?.kind ?? kind,
            initialCategoryId: draft?.categoryId ?? categoryId,
            draft: draft,
            initialDate: date,
            startRepeating: startRepeating),
        fullscreenDialog: true,
        maxWidth: 560, // en tablet, la entrada rápida no se estira (teclado de tamaño razonable)
      ),
    );
    if (result == null) return;
    final (txnId, repo, label, scheduleId, edited) = result;
    if (edited) {
      messenger.showSnackBar(SnackBar(content: Text(label)));
      return;
    }
    messenger.showSnackBar(SnackBar(
      content: Text(label),
      action: SnackBarAction(label: undo, onPressed: () async {
        if (scheduleId != null) await repo.deleteSchedule(scheduleId);
        await repo.deleteTxn(txnId);
      }),
    ));
  }

  @override
  ConsumerState<QuickEntryPage> createState() => _QuickEntryPageState();
}

class _QuickEntryPageState extends ConsumerState<QuickEntryPage> {
  late EntryKind kind = widget.initialKind;
  _Step step = _Step.cats;
  Category? parent;
  Category? chosen;
  String query = '';
  final searchCtrl = TextEditingController();
  AmountExpression expr = const AmountExpression();
  String? accountId;
  String? toAccountId;
  late DateTime date = widget.initialDate ?? DateTime.now();
  String note = '';
  bool showNote = false;
  List<String> recent = const [];
  bool saving = false;

  /// Importe escrito en participaciones / en la moneda de la cripto (cuentas que siguen un fondo o una cripto).
  bool inUnits = false;
  final _assets = <String, Future<Asset?>>{};
  Future<Asset?> _assetOf(Account a) => _assets.putIfAbsent(a.id, () => ref.read(investmentsProvider).assetOf(a));
  RepeatChoice? repeat;

  /// Reparto entre categorías: la primera se queda con lo que no se asigne a las demás (se recalcula al guardar).
  List<(String, int)>? split;

  /// Beneficiario, etiquetas y fotos nuevas.
  EntryDetails details = const EntryDetails();

  @override
  void initState() {
    super.initState();
    if (kind == EntryKind.transfer) step = _Step.amount;
    _loadDefaults();
  }

  String get _kindKey => kind == EntryKind.income ? 'income' : 'expense';

  Future<void> _loadDefaults() async {
    final repo = ref.read(repositoryProvider);
    final jarId = ref.read(currentJarIdProvider);
    final prefs = await repo.readPrefs();
    final r = await repo.recentCategoryIds(jarId, _kindKey);
    if (!mounted) return;
    final d = widget.draft;
    setState(() {
      accountId = d?.accountId ?? prefs['lastAccount:$jarId'];
      _baseAccountId = accountId;
      recent = r;
      if (d != null) {
        toAccountId = d.toAccountId;
        expr = AmountExpression(d.amountText);
        note = d.note;
        if (d.date != null) date = d.date!;
        if (d.split != null && d.split!.length > 1) split = d.split;
      }
    });
    // Al editar un movimiento apuntado en unidades (BTC, participaciones): se abre en unidades.
    if (d != null && d.isEdit && d.unitsMinor != null && d.unitsMinor != 0) {
      final acc = (ref.read(accountsProvider).value ?? const <AccountBalance>[]).where((b) => b.account.id == d.accountId).firstOrNull?.account;
      final asset = acc == null ? null : await _assetOf(acc);
      if (asset != null && mounted) {
        setState(() {
          inUnits = true;
          expr = AmountExpression(unitsText(d.unitsMinor!.abs(), asset.scale), 8);
        });
      }
    }
    // Al editar (o duplicar): beneficiario y etiquetas del original.
    final src = d?.sourceTxnId;
    if (src != null) {
      final payee = await repo.payeeOf(src);
      final tags = await repo.tagIdsOf(src);
      if (mounted) setState(() => details = EntryDetails(payee: payee?.name ?? '', tagIds: tags));
    }
    if (widget.initialCategoryId != null) {
      final cats = await ref.read(categoriesProvider.future);
      final c = cats.where((c) => c.id == widget.initialCategoryId).firstOrNull;
      if (c != null && mounted) _choose(c, cats);
    }
  }

  Future<void> _reloadRecent() async {
    final r = await ref.read(repositoryProvider).recentCategoryIds(ref.read(currentJarIdProvider), _kindKey);
    if (mounted) setState(() => recent = r);
  }

  bool _askedRepeat = false;

  /// Cambia entre escribir en dinero o en unidades. Al editar, en unidades se parte de las que tenía el movimiento.
  void _setUnits(bool v, Asset asset) {
    if (v == inUnits) return;
    final d = widget.draft;
    setState(() {
      inUnits = v;
      if (v && d != null && d.isEdit && d.unitsMinor != null && d.unitsMinor != 0 && d.accountId == accountId) {
        expr = AmountExpression(unitsText(d.unitsMinor!.abs(), asset.scale), 8);
      } else if (!v && d != null && d.isEdit) {
        expr = AmountExpression(d.amountText);
      } else {
        expr = expr.withDecimals(v ? 8 : 2);
      }
    });
  }

  /// Cuenta de partida (la última usada o la del borrador) y si el usuario ya eligió una a mano: entonces la cuenta
  /// por defecto de la categoría no la cambia.
  String? _baseAccountId;
  bool _accountPicked = false;

  /// Al elegir categoría: su cuenta por defecto (o la de su categoría padre), solo en movimientos nuevos.
  void _applyCategoryAccount(Category c, List<Category> all) {
    if (widget.draft != null || _accountPicked || kind == EntryKind.transfer) return;
    final p = c.parentId == null ? null : all.where((x) => x.id == c.parentId).firstOrNull;
    final def = c.defaultAccountId ?? p?.defaultAccountId;
    final accounts = ref.read(accountsProvider).value ?? const <AccountBalance>[];
    final ok = def != null && accounts.any((a) => a.account.id == def);
    accountId = ok ? def : _baseAccountId;
  }

  void _choose(Category c, List<Category> all) {
    HapticFeedback.selectionClick();
    if (widget.startRepeating && !_askedRepeat) {
      _askedRepeat = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final (ok, choice) = await showRepeatSheet(context, repeat);
        if (ok && mounted) setState(() => repeat = choice);
      });
    }
    final p = c.parentId == null ? null : all.where((x) => x.id == c.parentId).firstOrNull;
    setState(() {
      _applyCategoryAccount(c, all);
      chosen = c;
      parent = p ?? (c.parentId == null ? c : null);
      step = _Step.amount;
      query = '';
      searchCtrl.clear();
    });
  }

  void _open(Category c, List<Category> all) {
    final subs = all.where((x) => x.parentId == c.id).toList();
    if (subs.isEmpty) return _choose(c, all);
    HapticFeedback.selectionClick();
    setState(() {
      parent = c;
      step = _Step.sub;
    });
  }

  void _back() {
    setState(() {
      if (step == _Step.amount && kind != EntryKind.transfer && chosen?.parentId != null) {
        step = _Step.sub;
      } else {
        step = _Step.cats;
      }
    });
  }

  Future<void> _save(List<AccountBalance> accounts, Jar jar) async {
    final s = context.s;
    final locale = Localizations.localeOf(context).languageCode;
    final cents = expr.cents;
    if (saving || accounts.isEmpty) return;
    final repo = ref.read(repositoryProvider);
    final from = accounts.firstWhere((a) => a.account.id == accountId, orElse: () => accounts.first).account;
    // En unidades (cripto, fondos): lo que cuenta son las unidades, que pueden ser menos de un céntimo (0,000002 BTC).
    final unitsSave = inUnits && kind != EntryKind.transfer && from.assetId != null && chosen != null;
    if (unitsSave ? expr.value <= 0 : cents <= 0) return;
    final scale = Currencies.scaleOf(from.currency);
    final minor = scale == 2 ? cents : Money.fromDecimal(cents / 100, from.currency);
    setState(() => saving = true);
    String txnId;
    String? scheduleId;
    final to = kind == EntryKind.transfer ? _toAccount(accounts)?.account : null;
    if (kind == EntryKind.transfer && (to == null || to.id == from.id)) {
      setState(() => saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.sameAccount)));
      return;
    }
    final r = widget.draft?.isEdit == true ? null : repeat;
    final editId = widget.draft?.editTxnId;
    // Reparto: la primera categoría se queda con el resto del importe actual.
    List<(String, int)>? parts;
    if (split != null && kind != EntryKind.transfer) {
      final others = split!.skip(1).toList();
      final int rest = minor - others.fold<int>(0, (a, p) => a + p.$2);
      if (rest < 0) {
        setState(() => saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.splitTooMuch)));
        return;
      }
      parts = <(String, int)>[(split!.first.$1, rest), ...others].where((p) => p.$2 > 0).toList();
    }
    if (unitsSave && r == null) {
      // En unidades (0,0001 BTC): se apunta (o se cambia) por su valor al precio de ese día y con esas unidades exactas.
      final inv = ref.read(investmentsProvider);
      final done = editId == null
          ? await inv.recordUnits(account: from, kind: _kindKey, categoryId: chosen!.id, units: expr.value, date: dateKey(date), note: note)
          : await inv.updateUnits(editId, account: from, kind: _kindKey, categoryId: chosen!.id, units: expr.value, date: dateKey(date), note: note);
      if (!mounted) return;
      if (done == null) {
        setState(() => saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.noPriceForUnits)));
        return;
      }
      await _applyDetails(jar.id, done.$1);
      await repo.setPref('lastAccount:${jar.id}', from.id);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      Navigator.of(context)
          .pop((done.$1, repo, '${editId != null ? s.changesSaved : s.saved} · ${Money.format(done.$2, from.currency, locale: locale)}', null, false));
      return;
    }
    if (editId != null) {
      // Edición: mismo movimiento, con los datos nuevos.
      await repo.updateTxn(editId,
          kind: kind == EntryKind.transfer ? 'transfer' : _kindKey,
          accountId: from.id,
          toAccountId: to?.id,
          categoryId: kind == EntryKind.transfer ? null : chosen!.id,
          amountMinor: minor,
          currency: from.currency,
          toCurrency: to?.currency,
          date: dateKey(date),
          note: note,
          split: kind == EntryKind.transfer ? null : parts);
      txnId = editId;
    } else if (r != null) {
      // Programado: la primera vez es la fecha elegida; el resto las genera el motor.
      scheduleId = await repo.createSchedule(
        jarId: jar.id,
        kind: kind == EntryKind.transfer ? 'transfer' : _kindKey,
        accountId: from.id,
        toAccountId: to?.id,
        categoryId: kind == EntryKind.transfer ? null : chosen!.id,
        amountMinor: minor,
        note: note,
        freq: r.freq,
        interval: r.interval,
        startDate: dateKey(date),
        endDate: r.end == null ? null : dateKey(r.end!),
        autoPost: r.autoPost,
        time: r.time,
      );
      txnId = deterministicId('schedule:$scheduleId', dateKey(date));
    } else if (kind == EntryKind.transfer) {
      txnId = await repo.addTransfer(jarId: jar.id, fromAccountId: from.id, toAccountId: to!.id, amountMinor: minor,
          currency: from.currency, toCurrency: to.currency, date: dateKey(date), note: note);
    } else {
      txnId = await repo.addIncomeExpense(jarId: jar.id, kind: _kindKey, accountId: from.id, currency: from.currency,
          split: parts ?? [(chosen!.id, minor)], date: dateKey(date), note: note);
    }
    // Detalles (no en los programados: se aplican a movimientos ya apuntados).
    if (scheduleId == null) await _applyDetails(jar.id, txnId);
    await repo.setPref('lastAccount:${jar.id}', from.id);
    HapticFeedback.mediumImpact();
    if (!mounted) return;
    final label = '${editId != null ? s.changesSaved : r == null ? s.saved : '${s.scheduled} · ${s.freqLabel(r.freq, r.interval).toLowerCase()}'} · '
        '${Money.format(minor, from.currency, locale: locale)}';
    Navigator.of(context).pop((txnId, repo, label, scheduleId, editId != null));
  }

  Future<void> _applyDetails(String jarId, String txnId) async {
    final repo = ref.read(repositoryProvider);
    final isEdit = widget.draft?.isEdit == true;
    if (details.payee.isNotEmpty || isEdit) await repo.setPayee(txnId, await repo.payeeNamed(jarId, details.payee));
    if (details.tagIds.isNotEmpty || isEdit) await repo.setTags(jarId, txnId, details.tagIds);
    if (details.newFiles.isNotEmpty) {
      final base = await attachmentsBase();
      for (final f in details.newFiles) {
        await repo.addAttachment(jarId, txnId, f, base);
      }
    }
  }

  AccountBalance? _toAccount(List<AccountBalance> accounts) {
    if (toAccountId != null) return accounts.where((a) => a.account.id == toAccountId).firstOrNull;
    return accounts.where((a) => a.account.id != (accountId ?? accounts.firstOrNull?.account.id)).firstOrNull;
  }

  @override
  void dispose() {
    searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final jar = ref.watch(currentJarProvider);
    final cats = ref.watch(categoriesProvider).value ?? const <Category>[];
    final accounts = ref.watch(accountsProvider).value ?? const <AccountBalance>[];
    if (jar == null) return const Scaffold(body: SizedBox.shrink());

    return PopScope(
      canPop: step == _Step.cats || kind == EntryKind.transfer || widget.draft != null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _header(s, jar),
              const SizedBox(height: 12),
              Expanded(
                child: switch (step) {
                  _Step.cats => _catsStep(s, jar, cats),
                  _Step.sub => _subStep(s, jar, cats),
                  _Step.amount => _amountStep(s, jar, accounts),
                },
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _header(S s, Jar jar) {
    final a = context.accent;
    return Row(children: [
      if (step == _Step.cats || kind == EntryKind.transfer || widget.draft != null)
        RoundIconButton(Icons.close_rounded, tooltip: s.close, onPressed: () => Navigator.pop(context))
      else
        RoundIconButton(Icons.arrow_back_rounded, tooltip: s.back, onPressed: _back),
      const SizedBox(width: 8),
      Expanded(
        child: GuideTarget('qe.kind', child: SegmentedButton<EntryKind>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: a.container,
            selectedForegroundColor: a.light,
            foregroundColor: T.textDim,
            side: BorderSide(color: T.outline),
            textStyle: T.tx(14, FontWeight.w700),
            minimumSize: const Size(0, 44),
          ),
          segments: [
            ButtonSegment(value: EntryKind.expense, label: Text(s.expense)),
            ButtonSegment(value: EntryKind.income, label: Text(s.incomeOne)),
            ButtonSegment(value: EntryKind.transfer, label: Text(s.transferShort)),
          ],
          selected: {kind},
          onSelectionChanged: (v) {
            setState(() {
              kind = v.first;
              step = kind == EntryKind.transfer ? _Step.amount : _Step.cats;
              chosen = null;
              parent = null;
              query = '';
              searchCtrl.clear();
            });
            _reloadRecent();
          },
        )),
      ),
    ]);
  }

  // ───────────── Paso 1: categorías ─────────────

  Widget _catsStep(S s, Jar jar, List<Category> all) {
    final list = all.where((c) => c.kind == _kindKey).toList();
    final tops = list.where((c) => c.parentId == null).toList();
    final byId = {for (final c in list) c.id: c};
    final q = query.trim().toLowerCase();

    final search = TextField(
      key: const ValueKey('cat-search'),
      controller: searchCtrl,
      onChanged: (v) => setState(() => query = v),
      textInputAction: TextInputAction.search,
      style: T.tx(15, FontWeight.w500, T.text),
      decoration: InputDecoration(
        hintText: s.searchIn(jar.name),
        prefixIcon: Icon(Icons.search_rounded, color: T.textDim),
        fillColor: T.surf1,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
      ),
    );

    // El buscador se queda siempre en el mismo sitio del árbol: si cambiara de sitio al escribir,
    // Flutter lo recrearía y se perdería el foco (se cerraba el teclado a la primera letra).
    return Column(children: [
      search,
      Expanded(child: q.isNotEmpty ? _searchResults(s, jar, list, byId) : _catGrid(s, jar, list, tops, byId)),
    ]);
  }

  Widget _searchResults(S s, Jar jar, List<Category> list, Map<String, Category> byId) {
    final q = query.trim().toLowerCase();
    final results = list.where((c) => c.name.toLowerCase().contains(q)).toList();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Panel(
        padding: const EdgeInsets.symmetric(vertical: 6),
        radius: 24,
        child: ListView(children: [
          for (final c in results)
            ListTile(
              minTileHeight: 52,
              leading: TonalIcon(c.icon, T.categoryColor(c.color), size: 32, radius: 12),
              title: Text.rich(TextSpan(children: [
                if (c.parentId != null && byId[c.parentId] != null)
                  TextSpan(text: '${byId[c.parentId]!.name} › ', style: T.tx(15, FontWeight.w500, T.textDim)),
                TextSpan(text: c.name, style: T.tx(15, FontWeight.w700, T.text)),
              ])),
              onTap: () => _choose(c, list),
            ),
          ListTile(
            minTileHeight: 52,
            title: Text(s.create(query.trim()), style: T.tx(15, FontWeight.w700, context.accent.color)),
            onTap: () async {
              final repo = ref.read(repositoryProvider);
              final id = await repo.createCategory(jarId: jar.id, kind: _kindKey, name: query.trim());
              final fresh = await repo.watchCategories(jar.id).first;
              if (!mounted) return;
              _choose(fresh.firstWhere((c) => c.id == id), fresh);
            },
          ),
        ]),
      ),
    );
  }

  Widget _catGrid(S s, Jar jar, List<Category> list, List<Category> tops, Map<String, Category> byId) {
    final favIds = recent.isNotEmpty ? recent : tops.take(4).map((c) => c.id).toList();
    final favs = [for (final id in favIds) if (byId[id] != null) byId[id]!];

    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 8),
          child: Text(s.favorites, style: T.tx(13, FontWeight.w700, T.textDim)),
        ),
      ),
      SliverToBoxAdapter(
        child: SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: favs.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final c = favs[i];
              return ActionChip(
                onPressed: () => _choose(c, list),
                avatar: Icon(iconForCat(c), size: 16, color: T.categoryColor(c.color), fill: 1),
                label: Text(c.name),
                labelStyle: T.tx(13, FontWeight.w600, T.text),
                backgroundColor: T.surf2,
                side: BorderSide.none,
                shape: const StadiumBorder(),
              );
            },
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Text(s.all, style: T.tx(13, FontWeight.w700, T.textDim)),
        ),
      ),
      SliverGrid(
        gridDelegate: _catGridDelegate(context),
        delegate: SliverChildListDelegate([
          for (final (i, c) in tops.indexed)
            _wrapTarget(i == 0 ? 'qe.cat0' : null, _CatCell(
              name: c.name,
              icon: TonalIcon(c.icon, T.categoryColor(c.color), size: 56, radius: 20),
              onTap: () => _open(c, list),
              onLongPress: () => showCategorySheet(context, ref, c.id),
            )),
          _CatCell(
            name: s.newCategory,
            icon: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: T.outline, width: 1.5)),
              child: Icon(Icons.add_rounded, color: T.textDim),
            ),
            onTap: () async {
              final name = await askText(context, title: s.categoryName);
              if (name == null || name.isEmpty) return;
              await ref.read(repositoryProvider).createCategory(jarId: jar.id, kind: _kindKey, name: name);
            },
          ),
        ]),
      ),
    ]);
  }

  IconData iconForCat(Category c) => iconFor(c.icon);

  Widget _wrapTarget(String? id, Widget child) => id == null ? child : GuideTarget(id, child: child);

  // ───────────── Paso 2: subcategorías ─────────────

  Widget _subStep(S s, Jar jar, List<Category> all) {
    final p = parent!;
    final subs = all.where((c) => c.parentId == p.id).toList();
    final a = context.accent;
    final color = T.categoryColor(p.color);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.all(4),
        child: Row(children: [
          TonalIcon(p.icon, color, size: 52, radius: 18),
          const SizedBox(width: 14),
          Expanded(child: Text(p.name, style: T.tx(24, FontWeight.w800, T.text))),
        ]),
      ),
      const SizedBox(height: 12),
      Expanded(
        child: GridView(
          gridDelegate: _catGridDelegate(context),
          children: [
            // «Todo <categoría>»: apuntar en el padre, sin subcategoría.
            _CatCell(
              name: s.allOf(p.name),
              icon: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: color.withValues(alpha: 0.6), width: 1.5),
                ),
                child: Icon(iconFor(p.icon), color: color, size: 28, fill: 1),
              ),
              onTap: () => _choose(p, all),
            ),
            for (final (i, c) in subs.indexed)
              _wrapTarget(i == 0 ? 'qe.sub0' : null, _CatCell(
                name: c.name,
                icon: TonalIcon(c.icon, T.categoryColor(c.color), size: 56, radius: 20),
                onTap: () => _choose(c, all),
                onLongPress: () => showCategorySheet(context, ref, c.id),
              )),
            _CatCell(
              name: s.newCategory,
              icon: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: T.outline, width: 1.5)),
                child: Icon(Icons.add_rounded, color: a.color),
              ),
              onTap: () async {
                final name = await askText(context, title: s.categoryName);
                if (name == null || name.isEmpty) return;
                await ref.read(repositoryProvider).createCategory(
                    jarId: jar.id, kind: _kindKey, name: name, parentId: p.id, icon: p.icon, color: p.color);
              },
            ),
          ],
        ),
      ),
    ]);
  }

  // ───────────── Paso 3: importe ─────────────

  Widget _amountStep(S s, Jar jar, List<AccountBalance> accounts) {
    final locale = Localizations.localeOf(context).languageCode;
    final a = context.accent;
    final from = accounts.where((x) => x.account.id == accountId).firstOrNull ?? accounts.firstOrNull;
    final to = _toAccount(accounts);
    final currency = from?.account.currency ?? jar.baseCurrency;
    final cents = expr.cents;
    final color = switch (kind) { EntryKind.expense => T.expense, EntryKind.income => T.income, _ => a.color }; // transferencia: el acento
    final verb = widget.draft?.isEdit == true
        ? s.saveChanges
        : switch (kind) { EntryKind.expense => s.saveExpense, EntryKind.income => s.saveIncome, _ => s.doTransfer };
    final unitsMode = inUnits && from?.account.assetId != null && kind != EntryKind.transfer;
    final simple = ref.watch(settingsProvider.select((x) => x.simple));
    final shown = unitsMode
        ? (locale == 'en' ? expr.text.replaceAll(',', '.') : expr.text)
        : Money.format(cents, currency == 'EUR' || Currencies.scaleOf(currency) == 2 ? currency : 'EUR', locale: locale);

    String dateText() {
      final today = DateTime.now();
      final d0 = DateTime(today.year, today.month, today.day);
      final diff = d0.difference(DateTime(date.year, date.month, date.day)).inDays;
      return switch (diff) { 0 => s.today, 1 => s.yesterday, 2 => s.dayBefore, _ => s.shortDate(date) };
    }

    Future<void> pickAccount({required bool isTo}) async {
      final cur = isTo ? to?.account.id : from?.account.id;
      // Las deudas se apuntan desde Deudas (salvo que ya fuera esa la cuenta del movimiento).
      final id = await showAccountPicker(context, ref,
          title: isTo ? s.toAccount : s.account, selected: cur, include: (x) => !Debts.isDebt(x) || x.id == cur);
      if (id != null) {
        setState(() {
          if (isTo) {
            toAccountId = id;
          } else {
            accountId = id;
            _accountPicked = true;
          }
        });
      }
    }

    Future<void> pickDate() async {
      final today = DateTime.now();
      final opts = [0, 1, 2].map((d) => DateTime(today.year, today.month, today.day - d)).toList();
      final r = await showOptionsSheet<int>(context, title: s.date, options: [
        (label: s.today, sub: s.shortDate(opts[0]), trailing: null, value: 0, selected: dateKey(date) == dateKey(opts[0])),
        (label: s.yesterday, sub: s.shortDate(opts[1]), trailing: null, value: 1, selected: dateKey(date) == dateKey(opts[1])),
        (label: s.dayBefore, sub: s.shortDate(opts[2]), trailing: null, value: 2, selected: dateKey(date) == dateKey(opts[2])),
        (label: s.pickDate, sub: null, trailing: null, value: 3, selected: false),
      ]);
      if (r == null) return;
      if (r < 3) return setState(() => date = opts[r]);
      if (!mounted) return;
      final picked = await showDatePicker(
          context: context, initialDate: date, firstDate: DateTime(2000), lastDate: DateTime(today.year + 5));
      if (picked != null) setState(() => date = picked);
    }

    final keys = ['7', '8', '9', '÷', '4', '5', '6', '×', '1', '2', '3', '−', ',', '0', '⌫', '+'];

    final topWidgets = <Widget>[
      if (kind == EntryKind.transfer)
        Row(children: [
          Expanded(child: _AccountBox(label: s.from, name: from?.account.name ?? '—', onTap: () => pickAccount(isTo: false))),
          Padding(padding: EdgeInsets.symmetric(horizontal: 4), child: Icon(Icons.arrow_forward_rounded, color: T.textDim)),
          Expanded(child: _AccountBox(label: s.to, name: to?.account.name ?? '—', onTap: () => pickAccount(isTo: true))),
        ])
      else if (chosen != null)
        Center(
          child: Material(
            color: T.surf1,
            borderRadius: BorderRadius.circular(999),
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: _back,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 16, 6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  TonalIcon(chosen!.icon, T.categoryColor(chosen!.color), size: 32, radius: 999),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text.rich(
                      TextSpan(children: [
                        if (chosen!.parentId != null && parent != null)
                          TextSpan(text: '${parent!.name} › ', style: T.tx(14, FontWeight.w500, T.textDim)),
                        TextSpan(text: chosen!.name, style: T.tx(14, FontWeight.w700, T.text)),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      const SizedBox(height: 8),
      Semantics(
        liveRegion: true,
        child: Column(children: [
          FittedBox(child: Text(shown, style: T.tx(56, FontWeight.w800, color).copyWith(letterSpacing: -1.5))),
          SizedBox(height: 20, child: Text(expr.hasOperator ? expr.text : jar.name, style: T.tx(14, FontWeight.w500, T.textDim))),
        ]),
      ),
      const SizedBox(height: 12),
      // La cuenta, destacada (se elige sola con la cuenta por defecto de la categoría) y, en cripto, € o unidades.
      if (kind != EntryKind.transfer && from != null)
        Row(children: [
          Expanded(
            child: GuideTarget('qe.account', child: _AccountField(account: from.account, label: s.account, onTap: () => pickAccount(isTo: false))),
          ),
          if (!simple && (from.account.assetId != null || from.account.group == 'crypto') && repeat == null)
            FutureBuilder<Asset?>(
              future: _assetOf(from.account),
              builder: (ctx, snap) {
                final asset = snap.data;
                // Cripto sin configurar: el botón sale igual y, al tocarlo, se configura en un momento.
                if (asset == null && from.account.group == 'crypto' && snap.connectionState == ConnectionState.done) {
                  final guess = guessCryptoQuery(from.account.name).toUpperCase();
                  return Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: GuideTarget('qe.units', child: _UnitsToggle(
                      money: Currencies.symbolOf(currency),
                      unit: guess.isEmpty || guess.length > 5 ? s.unitsShort : guess,
                      units: false,
                      onChanged: (v) async {
                        if (!v) return;
                        final created = await setupCryptoQuick(context, ref, from.account, from.balanceMinor);
                        if (created == null || !mounted) return;
                        _assets[from.account.id] = Future.value(created);
                        _setUnits(true, created);
                      },
                    )),
                  );
                }
                if (asset == null) return const SizedBox.shrink();
                final unit = Investments.unitLabel(asset) ?? s.unitsShort;
                return Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: GuideTarget('qe.units', child: _UnitsToggle(
                    money: Currencies.symbolOf(currency),
                    unit: unit,
                    units: inUnits,
                    onChanged: (v) => _setUnits(v, asset),
                  )),
                );
              },
            ),
        ]),
      const SizedBox(height: 8),
      // El resto, siempre en el mismo orden y del mismo tamaño.
      Row(children: [
        for (final o in [
          ('qe.date', Icons.calendar_today_rounded, dateText(), pickDate, false),
          ('qe.note', Icons.notes_rounded, note.isEmpty ? s.note : note, () => setState(() => showNote = !showNote), showNote || note.isNotEmpty),
          if (!simple && widget.draft?.isEdit != true && split == null)
            ('qe.repeat', Icons.event_repeat_rounded, repeat == null ? s.repeat : '${s.freqLabel(repeat!.freq, repeat!.interval)}${repeat!.time == null ? '' : ' · ${repeat!.time}'}',
                () async {
              final (ok, c) = await showRepeatSheet(context, repeat);
              if (ok) setState(() => repeat = c);
            }, repeat != null),
          if (!simple && kind != EntryKind.transfer && chosen != null && repeat == null && !unitsMode)
            ('qe.split', Icons.call_split_rounded, split == null ? s.split : s.splitN(split!.length), () async {
              final r = await showSplitSheet(context, ref,
                  kind: _kindKey, firstCategoryId: chosen!.id, totalCents: cents, currency: currency, current: split);
              if (r != null) setState(() => split = r.length > 1 ? r : null);
            }, split != null),
          if (!simple && repeat == null)
            ('qe.details', Icons.more_horiz_rounded, details.count == 0 ? s.details : s.detailsN(details.count), () async {
              final r = await showDetailsSheet(context, ref, details);
              if (r != null) setState(() => details = r);
            }, details.count > 0),
        ])
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: GuideTarget(o.$1, child: _OptionButton(icon: o.$2, label: o.$3, onTap: o.$4, active: o.$5)),
            ),
          ),
      ]),
      if (showNote) ...[
        const SizedBox(height: 10),
        TextField(
          autofocus: true,
          controller: TextEditingController(text: note)..selection = TextSelection.collapsed(offset: note.length),
          onChanged: (v) => note = v,
          onSubmitted: (_) => setState(() => showNote = false),
          textCapitalization: TextCapitalization.sentences,
          style: T.tx(15, FontWeight.w500, T.text),
          decoration: InputDecoration(hintText: s.note, isDense: true),
        ),
      ],
    ];
    final keypad = Expanded(
        child: GuideTarget('qe.keypad', child: LayoutBuilder(builder: (context, c) {
          final h = (c.maxHeight - 3 * 8) / 4;
          return GridView.count(
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 4,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: ((c.maxWidth - 3 * 8) / 4) / h.clamp(44, 200),
            children: [
              for (final k in keys)
                _Key(
                  label: k,
                  isOp: '+−×÷'.contains(k),
                  onTap: () {
                    HapticFeedback.lightImpact();
                    setState(() => expr = expr.press(k));
                  },
                  onLongPress: k == '⌫' ? () => setState(() => expr = const AmountExpression()) : null,
                ),
            ],
          );
        })),
      );
    final saveButton = GuideTarget('qe.save', child: SizedBox(
        height: 56,
        child: FilledButton(
          onPressed: (unitsMode ? expr.value > 0 : cents > 0) && !saving ? () => _save(accounts, jar) : null,
          style: FilledButton.styleFrom(
            backgroundColor: a.color,
            foregroundColor: a.ink,
            disabledBackgroundColor: T.surf2,
            disabledForegroundColor: T.textDim,
            textStyle: T.tx(17, FontWeight.w800),
          ),
          child: Text(unitsMode ? (expr.value > 0 ? '$verb · $shown' : verb) : (cents > 0 ? '$verb · ${Money.format(cents, currency, locale: locale)}' : verb)),
        ),
      ));
    // Móvil en horizontal: los datos a la izquierda y el teclado a la derecha (si no, no cabe en altura).
    final size = MediaQuery.sizeOf(context);
    if (size.width > size.height && size.height < 520) {
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: topWidgets))),
        const SizedBox(width: 16),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [keypad, const SizedBox(height: 8), saveButton])),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ...topWidgets,
      const SizedBox(height: 12),
      keypad,
      const SizedBox(height: 12),
      saveButton,
    ]);
  }
}

/// Cuadrícula de categorías (4 columnas): icono 56 + hasta 2 líneas de texto, respetando el tamaño de letra del sistema.
SliverGridDelegate _catGridDelegate(BuildContext context) => SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 4,
      mainAxisSpacing: 4,
      crossAxisSpacing: 4,
      mainAxisExtent: 6 + 56 + 8 + 2 * MediaQuery.textScalerOf(context).scale(12) * 1.4 + 10,
    );

/// Datos para abrir la entrada rápida ya rellena (p. ej. al duplicar un movimiento).
/// La fecha no se copia: siempre es hoy.
class EntryDraft {
  final EntryKind kind;
  final String? categoryId;
  final String? accountId;
  final String? toAccountId;
  final int amountCents;
  final String note;

  /// Si se edita un movimiento existente: su id (se guarda encima) y su fecha.
  final String? editTxnId;
  final DateTime? date;

  /// Reparto entre categorías del original (categoría, céntimos) y de dónde copiar beneficiario y etiquetas.
  final List<(String, int)>? split;
  final String? sourceTxnId;

  /// Unidades del original (en la escala de su activo), si se apuntó por unidades.
  final int? unitsMinor;
  const EntryDraft(
      {required this.kind,
      this.categoryId,
      this.accountId,
      this.toAccountId,
      this.amountCents = 0,
      this.note = '',
      this.editTxnId,
      this.date,
      this.split,
      this.sourceTxnId,
      this.unitsMinor});

  bool get isEdit => editTxnId != null;

  /// Texto del teclado para un importe en céntimos: 1250 → «12,5», 1205 → «12,05», 1200 → «12».
  String get amountText {
    if (amountCents <= 0) return '0';
    final euros = amountCents ~/ 100;
    final cents = amountCents % 100;
    if (cents == 0) return '$euros';
    final dec = cents.toString().padLeft(2, '0');
    return '$euros,${dec.endsWith('0') ? dec[0] : dec}';
  }
}

class _CatCell extends StatelessWidget {
  final String name;
  final Widget icon;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const _CatCell({required this.name, required this.icon, required this.onTap, this.onLongPress});

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Column(children: [
            icon,
            const SizedBox(height: 8),
            Text(name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: T.tx(12, FontWeight.w600, T.text)),
          ]),
        ),
      );
}

class _AccountBox extends StatelessWidget {
  final String label;
  final String name;
  final VoidCallback onTap;
  const _AccountBox({required this.label, required this.name, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: T.surf1,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: T.tx(11, FontWeight.w500, T.textDim)),
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.tx(14, FontWeight.w700, T.text)),
            ]),
          ),
        ),
      );
}

class _Key extends StatelessWidget {
  final String label;
  final bool isOp;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const _Key({required this.label, required this.isOp, required this.onTap, this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final a = context.accent;
    final isDel = label == '⌫';
    return Material(
      color: isOp || isDel ? T.surf2 : T.surf1,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Center(
          child: isDel
              ? Icon(Icons.backspace_outlined, color: T.text, semanticLabel: context.s.delete)
              : Text(label, style: T.tx(24, FontWeight.w600, isOp ? a.light : T.text)),
        ),
      ),
    );
  }
}

/// Unidades en texto para el teclado: 2000 (escala 8) → «0,00002».
String unitsText(int minor, int scale) {
  var t = (minor / _pow10(scale)).toStringAsFixed(scale.clamp(0, 8));
  if (t.contains('.')) t = t.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  return t.replaceAll('.', ',');
}

num _pow10(int n) {
  var v = 1;
  for (var i = 0; i < n; i++) {
    v *= 10;
  }
  return v;
}

/// La cuenta del movimiento, destacada: icono y color como en Saldo.
class _AccountField extends StatelessWidget {
  final Account account;
  final String label;
  final VoidCallback onTap;
  const _AccountField({required this.account, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: T.surf1,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 7, 10, 7),
            child: Row(children: [
              TonalIcon(account.icon, accountColor(account), size: 36, radius: 12),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(label, style: T.tx(11, FontWeight.w600, T.textDim)),
                  Text(account.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.tx(15, FontWeight.w800, T.text)),
                ]),
              ),
              Icon(Icons.expand_more_rounded, color: T.textDim),
            ]),
          ),
        ),
      );
}

/// Dinero o unidades de la cripto/fondo: dos opciones, la elegida resaltada con el color de cripto.
class _UnitsToggle extends StatelessWidget {
  final String money, unit;
  final bool units;
  final ValueChanged<bool> onChanged;
  const _UnitsToggle({required this.money, required this.unit, required this.units, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final c = T.categoryColor(2);
    Widget seg(String label, bool v) {
      final on = units == v;
      return Semantics(
        button: true,
        selected: on,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => onChanged(v),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            constraints: const BoxConstraints(minWidth: 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: on ? c.withValues(alpha: 0.22) : Colors.transparent, borderRadius: BorderRadius.circular(12)),
            child: Text(label, style: T.tx(14, FontWeight.w800, on ? c : T.textDim)),
          ),
        ),
      );
    }

    return Container(
      height: 50,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: T.surf1, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.withValues(alpha: 0.45))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [seg(money, false), seg(unit, true)]),
    );
  }
}

/// Opción secundaria al apuntar (fecha, nota, repetir…): todas iguales, en fila.
class _OptionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  const _OptionButton({required this.icon, required this.label, required this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) {
    final a = context.accent;
    return Material(
      color: active ? a.container : T.surf1,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(
          height: 54,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 19, color: active ? a.light : T.textDim),
            const SizedBox(height: 3),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.tx(11.5, FontWeight.w700, active ? a.light : T.text)),
            ),
          ]),
        ),
      ),
    );
  }
}

