import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/repository.dart';
import '../l10n/tutorial_strings.dart';
import '../state/providers.dart';
import 'theme.dart';

/// La app está bloqueada (pantalla del PIN): la guía no se dibuja encima.
final appLocked = ValueNotifier<bool>(false);

/// Navegador de la app: las guías lo usan para abrir pantallas desde el bocadillo (que está por encima de él).
/// Cada `MaterialApp` crea el suyo (una clave compartida haría que una app nueva heredase las pantallas de la anterior).
GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

// ───────────────────────── Destinos ─────────────────────────

/// Marca un elemento de la interfaz para que una guía pueda resaltarlo por su [id].
class GuideTarget extends StatefulWidget {
  final String id;
  final Widget child;
  const GuideTarget(this.id, {super.key, required this.child});

  @override
  State<GuideTarget> createState() => _GuideTargetState();
}

class _GuideTargetState extends State<GuideTarget> {
  @override
  void initState() {
    super.initState();
    GuideTargets._m[widget.id] = this;
  }

  @override
  void didUpdateWidget(GuideTarget old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      if (GuideTargets._m[old.id] == this) GuideTargets._m.remove(old.id);
      GuideTargets._m[widget.id] = this;
    }
  }

  @override
  void dispose() {
    if (GuideTargets._m[widget.id] == this) GuideTargets._m.remove(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

abstract final class GuideTargets {
  static final _m = <String, _GuideTargetState>{};

  /// Contexto del destino si está montado y en la pantalla de arriba (no tapado por otra ruta o un diálogo).
  static BuildContext? visible(String id) {
    final st = _m[id];
    if (st == null || !st.mounted) return null;
    final ctx = st.context;
    final route = ModalRoute.of(ctx);
    if (route != null && !route.isCurrent) return null;
    if (route != null && route.animation != null && route.animation!.status != AnimationStatus.completed) return null;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return ctx;
  }
}

// ───────────────────────── Guías ─────────────────────────

/// Un botón dentro del bocadillo.
class GuideAction {
  final String label;
  final IconData? icon;

  /// Se ejecuta con el contexto del navegador. Si [ends], la guía se cierra antes (y se vuelve a la hucha real).
  final Future<void> Function(BuildContext context, WidgetRef ref) run;
  final bool ends;
  final String? doneLabel;
  const GuideAction(this.label, this.run, {this.icon, this.ends = false, this.doneLabel});
}

class GuideStep {
  /// Elemento a resaltar; null: bocadillo en el centro.
  final String? target;
  final String text;

  /// Avanza cuando se toca el elemento resaltado (si no, con «Siguiente»).
  final bool tap;

  /// Tras tocar, qué elemento tiene que aparecer para seguir (por defecto, el del paso siguiente).
  final String? waitFor;
  final List<GuideAction> actions;

  /// Antes de mostrarse (ir a una pestaña, cerrar pantallas…).
  final Future<void> Function(BuildContext context, WidgetRef ref)? before;
  const GuideStep(this.target, this.text, {this.tap = false, this.waitFor, this.actions = const [], this.before});
}

class GuidedTour {
  final String id;
  final List<GuideStep> steps;

  /// Se practica en una hucha temporal que se borra al terminar.
  final bool practice;
  const GuidedTour(this.id, this.steps, {this.practice = true});
}

class GuideState {
  final GuidedTour? guide;
  final int index;
  const GuideState([this.guide, this.index = 0]);
  GuideStep? get step => guide == null || index >= guide!.steps.length ? null : guide!.steps[index];
  bool get active => guide != null;
}

/// Hucha de prácticas: se crea al empezar una guía y se borra entera al acabar (o al abrir la app si se quedó a medias).
abstract final class PracticeJar {
  static const _jarPref = 'practiceJar', _prevPref = 'practicePrev';

  static Future<String> create(Repository repo, String currentJar, String lang) async {
    await cleanup(repo);
    final color = await repo.jarColor(currentJar);
    final id = await repo.createJar(lang == 'en' ? 'Practice' : 'Prácticas', locale: lang, color: color);
    await repo.setPref(_jarPref, id);
    await repo.setPref(_prevPref, currentJar);
    return id;
  }

  /// Borra la hucha de prácticas si queda alguna. Devuelve la hucha a la que hay que volver (o null).
  static Future<String?> cleanup(Repository repo) async {
    final p = await repo.readPrefs();
    final id = p[_jarPref];
    if (id == null || id.isEmpty) return null;
    await repo.purgeJar(id);
    await repo.setPref(_jarPref, '');
    await repo.setPref(_prevPref, '');
    return p[_prevPref];
  }
}

class GuideController extends Notifier<GuideState> {
  @override
  GuideState build() => const GuideState();

  bool _busy = false;

  Future<void> start(GuidedTour g, BuildContext context) async {
    if (_busy) return;
    _busy = true;
    try {
      final nav = appNavigatorKey.currentState;
      nav?.popUntil((r) => r.isFirst);
      ref.read(shellTabProvider.notifier).set(0);
      if (g.practice) {
        final repo = ref.read(repositoryProvider);
        final lang = Localizations.localeOf(context).languageCode;
        final id = await PracticeJar.create(repo, ref.read(settingsProvider).jarId, lang);
        await ref.read(settingsProvider.notifier).setJar(id);
      }
      state = GuideState(g, 0);
    } finally {
      _busy = false;
    }
  }

  Future<void> next() async {
    final g = state.guide;
    if (g == null) return;
    if (state.index + 1 >= g.steps.length) return finish();
    state = GuideState(g, state.index + 1);
  }

  Future<void> back() async {
    final g = state.guide;
    if (g == null || state.index == 0) return;
    state = GuideState(g, state.index - 1);
  }

  /// Termina la guía: cierra lo abierto, vuelve a la hucha de antes y borra la de prácticas.
  Future<void> finish() async {
    final g = state.guide;
    if (g == null) return;
    state = const GuideState();
    appNavigatorKey.currentState?.popUntil((r) => r.isFirst);
    if (g.practice) {
      final repo = ref.read(repositoryProvider);
      final prefs = await repo.readPrefs();
      final prev = prefs['practicePrev'];
      final jars = await repo.watchJars().first;
      final back = jars.where((j) => j.id == prev).firstOrNull ?? jars.where((j) => j.id != prefs['practiceJar']).firstOrNull;
      if (back != null) await ref.read(settingsProvider.notifier).setJar(back.id);
      await PracticeJar.cleanup(repo);
    }
    ref.read(shellTabProvider.notifier).set(0);
  }
}

final guideProvider = NotifierProvider<GuideController, GuideState>(GuideController.new);

/// Va a una pestaña del menú principal, cerrando lo que haya encima.
Future<void> guideTab(BuildContext context, WidgetRef ref, int tab) async {
  appNavigatorKey.currentState?.popUntil((r) => r.isFirst);
  ref.read(shellTabProvider.notifier).set(tab);
}

// ───────────────────────── Capa por encima de la app ─────────────────────────

/// Oscurece la pantalla salvo el elemento del paso, que se puede tocar; el resto no responde.
class GuideOverlay extends ConsumerStatefulWidget {
  const GuideOverlay({super.key});

  @override
  ConsumerState<GuideOverlay> createState() => _GuideOverlayState();
}

class _GuideOverlayState extends ConsumerState<GuideOverlay> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  Duration _t = Duration.zero;
  int _shownIndex = -1;
  bool _armed = false;
  DateTime? _armedAt;
  DateTime _stepAt = DateTime.now();
  bool _scrolled = false;
  final _done = <String>{};
  final _key = GlobalKey();

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration t) {
    _t = t;
    final st = ref.read(guideProvider);
    final step = st.step;
    if (step == null) return;
    if (_armed) {
      final next = st.index + 1 < st.guide!.steps.length ? st.guide!.steps[st.index + 1] : null;
      final wait = step.waitFor ?? next?.target;
      final ready = wait == null
          ? DateTime.now().difference(_armedAt!) > const Duration(milliseconds: 450)
          : GuideTargets.visible(wait) != null && (wait != step.target || GuideTargets.visible(step.target!) == null);
      if (ready) {
        _armed = false;
        ref.read(guideProvider.notifier).next();
      }
    }
    if (mounted) setState(() {});
  }

  Rect? _rectOf(String id) {
    final ctx = GuideTargets.visible(id);
    final me = _key.currentContext?.findRenderObject();
    if (ctx == null || me is! RenderBox || !me.hasSize) return null;
    final box = ctx.findRenderObject() as RenderBox;
    final r = box.localToGlobal(Offset.zero, ancestor: me) & box.size;
    // Fuera de la pantalla (en una lista): se desplaza hasta verlo, una vez por paso.
    final screen = Offset.zero & me.size;
    if (!_scrolled && (r.top < 0 || r.bottom > screen.bottom)) {
      _scrolled = true;
      Scrollable.ensureVisible(ctx, alignment: 0.4, duration: const Duration(milliseconds: 250));
    }
    return r.intersect(screen).isEmpty ? null : r;
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(guideProvider);
    final step = appLocked.value ? null : st.step;
    if (st.step != null && step == null) return const SizedBox.shrink();
    if (step == null) {
      if (_ticker.isActive) _ticker.stop();
      _shownIndex = -1;
      return const SizedBox.shrink();
    }
    if (!_ticker.isActive) _ticker.start();
    if (_shownIndex != st.index) {
      _shownIndex = st.index;
      _armed = false;
      _scrolled = false;
      _stepAt = DateTime.now();
      // Lo que el paso necesita antes de mostrarse (ir a una pestaña…), con el navegador de la app.
      final before = step.before;
      if (before != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final nav = appNavigatorKey.currentContext;
          if (nav != null && nav.mounted) before(nav, ref);
        });
      }
    }
    final rect = step.target == null ? null : _rectOf(step.target!);
    final waiting = step.target != null && rect == null;
    return LayoutBuilder(
      key: _key,
      builder: (ctx, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        if (waiting) {
          // El elemento aún no está a la vista (cambiando de pantalla, o hay un diálogo encima): no estorbar.
          // Si tarda, una barra para seguir o salir.
          final long = DateTime.now().difference(_stepAt) > const Duration(seconds: 4);
          return long && !_armed ? Align(alignment: Alignment.bottomCenter, child: _StuckBar(index: st.index)) : const SizedBox.shrink();
        }
        final hole = rect?.inflate(6);
        final r = hole == null ? 0.0 : ((rect!.width - rect.height).abs() < 6 && rect.shortestSide <= 64) ? hole.shortestSide / 2 : 18.0;
        final pulse = (math.sin(_t.inMilliseconds / 260) + 1) / 2;
        return Stack(children: [
          // Velo (sin recibir toques: los recogen los bloques de alrededor).
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _VeilPainter(hole, r, context.accent.color, step.tap ? pulse : 0))),
          ),
          if (hole == null)
            Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {}))
          else ...[
            Positioned(left: 0, top: 0, right: 0, height: math.max(0, hole.top), child: _block()),
            Positioned(left: 0, top: hole.bottom, right: 0, bottom: 0, child: _block()),
            Positioned(left: 0, top: hole.top, width: math.max(0, hole.left), height: hole.height, child: _block()),
            Positioned(left: hole.right, top: hole.top, right: 0, height: hole.height, child: _block()),
            // El hueco deja pasar el toque al elemento de verdad y, si el paso es «tocar», arma el avance.
            Positioned.fromRect(
              rect: hole,
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerUp: (_) {
                  if (step.tap && !_armed) {
                    _armed = true;
                    _armedAt = DateTime.now();
                  }
                },
              ),
            ),
          ],
          _Bubble(
            step: step,
            index: st.index,
            count: st.guide!.steps.length,
            hole: hole,
            size: size,
            padding: MediaQuery.paddingOf(context),
            done: _done,
            onDone: (l) => setState(() => _done.add(l)),
          ),
        ]);
      },
    );
  }

  Widget _block() => GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {});
}

class _VeilPainter extends CustomPainter {
  final Rect? hole;
  final double radius;
  final Color accent;
  final double pulse;
  _VeilPainter(this.hole, this.radius, this.accent, this.pulse);

  @override
  void paint(Canvas canvas, Size size) {
    final all = Path()..addRect(Offset.zero & size);
    final veil = Paint()..color = Colors.black.withValues(alpha: 0.66);
    if (hole == null) {
      canvas.drawPath(all, veil);
      return;
    }
    final rr = RRect.fromRectAndRadius(hole!, Radius.circular(radius));
    canvas.drawPath(Path.combine(PathOperation.difference, all, Path()..addRRect(rr)), veil);
    canvas.drawRRect(rr, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = accent);
    if (pulse > 0) {
      final grow = 4 + 8 * pulse;
      canvas.drawRRect(rr.inflate(grow), Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = accent.withValues(alpha: 0.5 * (1 - pulse)));
    }
  }

  @override
  bool shouldRepaint(_VeilPainter old) => old.hole != hole || old.pulse != pulse || old.accent != accent;
}

class _Bubble extends ConsumerWidget {
  final GuideStep step;
  final int index, count;
  final Rect? hole;
  final Size size;
  final EdgeInsets padding;
  final Set<String> done;
  final ValueChanged<String> onDone;
  const _Bubble({
    required this.step,
    required this.index,
    required this.count,
    required this.hole,
    required this.size,
    required this.padding,
    required this.done,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = TutS.of(context);
    final a = context.accent;
    final ctl = ref.read(guideProvider.notifier);
    final last = index == count - 1;
    final width = math.min(380.0, size.width - 32);
    final body = Material(
      color: T.surf2,
      elevation: 3,
      shadowColor: Colors.black54,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 12, 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('${index + 1}/$count', style: T.tx(12, FontWeight.w700, a.color)),
            const Spacer(),
            if (!last)
              TextButton(
                onPressed: ctl.finish,
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: T.textDim),
                child: Text(t.exitGuide),
              ),
          ]),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Text(step.text, style: T.tx(15, FontWeight.w600, T.text).copyWith(height: 1.4)),
          ),
          if (step.tap) ...[
            const SizedBox(height: 6),
            Row(children: [
              Icon(Icons.touch_app_rounded, size: 16, color: a.color),
              const SizedBox(width: 6),
              Flexible(child: Text(t.tapHighlighted, style: T.tx(12, FontWeight.w700, a.color))),
            ]),
          ],
          if (step.actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final act in step.actions)
                done.contains(act.label) && act.doneLabel != null
                    ? Chip(
                        avatar: Icon(Icons.check_rounded, size: 18, color: a.light),
                        label: Text(act.doneLabel!),
                        backgroundColor: a.container,
                        side: BorderSide.none,
                        labelStyle: T.tx(13, FontWeight.w700, a.light),
                      )
                    : OutlinedButton.icon(
                        onPressed: () async {
                          if (act.ends) await ctl.finish();
                          final nav = appNavigatorKey.currentContext;
                          if (nav != null && nav.mounted) await act.run(nav, ref);
                          onDone(act.label);
                        },
                        icon: Icon(act.icon ?? Icons.arrow_forward_rounded, size: 18),
                        label: Text(act.label),
                      ),
            ]),
          ],
          const SizedBox(height: 4),
          Row(children: [
            if (index > 0) TextButton(onPressed: ctl.back, child: Text(t.back)),
            const Spacer(),
            if (!step.tap || step.target == null)
              FilledButton(onPressed: last ? ctl.finish : ctl.next, child: Text(last ? t.done : t.next)),
          ]),
        ]),
      ),
    );
    // Donde haya más sitio: encima o debajo de lo resaltado; sin nada resaltado, en el centro.
    final h = hole;
    final left = (size.width - width) / 2;
    if (h == null) {
      return Positioned(left: left, width: width, top: 0, bottom: 0, child: Center(child: body));
    }
    final above = h.top - padding.top;
    final below = size.height - h.bottom - padding.bottom;
    return below >= above
        ? Positioned(left: left, width: width, top: h.bottom + 14, child: body)
        : Positioned(left: left, width: width, bottom: size.height - h.top + 14, child: body);
  }
}

/// Cuando el paso no aparece (se cerró una pantalla, se canceló algo…): seguir o salir.
class _StuckBar extends ConsumerWidget {
  final int index;
  const _StuckBar({required this.index});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = TutS.of(context);
    final ctl = ref.read(guideProvider.notifier);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
        child: Material(
          color: T.surf2,
          elevation: 8,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(children: [
              Expanded(child: Text(t.guidePaused, style: T.tx(13, FontWeight.w600, T.textDim))),
              TextButton(onPressed: ctl.finish, child: Text(t.exitGuide)),
              FilledButton(onPressed: ctl.next, child: Text(t.next)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Atajo para lanzar una guía desde cualquier pantalla.
Future<void> startGuide(BuildContext context, WidgetRef ref, GuidedTour g) => ref.read(guideProvider.notifier).start(g, context);

/// Tests y capturas: olvida los destinos de una app anterior.
void resetGuideTargets() => GuideTargets._m.clear();
