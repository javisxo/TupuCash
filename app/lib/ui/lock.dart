import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pointycastle/export.dart' show SHA256Digest;

import '../data/repository.dart';
import '../l10n/strings.dart';
import '../state/providers.dart';
import 'theme.dart';
import 'widgets.dart';
import 'guide.dart';

/// Bloqueo de la app (SPEC §14): PIN propio (guardado como hash con sal, nunca en claro) y, si el móvil la tiene,
/// huella o cara. Se pide al abrir y al volver tras 1 minuto fuera.
class AppLock {
  static String _hash(String salt, String pin) {
    final d = SHA256Digest().process(Uint8List.fromList(utf8.encode('$salt:$pin')));
    return d.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static Future<void> setPin(Repository repo, String pin) async {
    final r = Random.secure();
    final salt = List.generate(16, (_) => r.nextInt(256)).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await repo.setPref('lockSalt', salt);
    await repo.setPref('lockPin', _hash(salt, pin));
  }

  static Future<bool> check(Repository repo, String pin) async {
    final p = await repo.readPrefs();
    final salt = p['lockSalt'], hash = p['lockPin'];
    return salt != null && hash != null && _hash(salt, pin) == hash;
  }

  /// ¿Hay huella o cara configurada en el móvil?
  static Future<bool> biometricsAvailable() async {
    try {
      final a = LocalAuthentication();
      return await a.canCheckBiometrics && await a.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> biometric(String reason) async {
    try {
      return await LocalAuthentication().authenticate(localizedReason: reason, biometricOnly: true, persistAcrossBackgrounding: true);
    } catch (_) {
      return false;
    }
  }
}

/// Envuelve la app: si el bloqueo está activo, la tapa hasta que se desbloquea.
class LockGate extends ConsumerStatefulWidget {
  final Widget child;
  const LockGate({super.key, required this.child});

  @override
  ConsumerState<LockGate> createState() => _LockGateState();
}

class _LockGateState extends ConsumerState<LockGate> with WidgetsBindingObserver {
  late bool locked = ref.read(settingsProvider).lock;
  DateTime? leftAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!ref.read(settingsProvider).lock) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      leftAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final away = leftAt == null ? Duration.zero : DateTime.now().difference(leftAt!);
      leftAt = null;
      if (away >= const Duration(minutes: 1)) setState(() => locked = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    appLocked.value = locked; // la guía no se dibuja encima del bloqueo
    return Stack(children: [
      // Bloqueada: lo de debajo ni se lee (lectores de pantalla) ni recibe toques.
      ExcludeSemantics(excluding: locked, child: IgnorePointer(ignoring: locked, child: widget.child)),
      if (locked) Positioned.fill(child: LockScreen(onUnlocked: () => setState(() => locked = false))),
    ]);
  }
}

class LockScreen extends ConsumerStatefulWidget {
  final VoidCallback onUnlocked;
  const LockScreen({super.key, required this.onUnlocked});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> {
  String pin = '';
  bool wrong = false;
  bool bio = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryBio());
  }

  Future<void> _tryBio() async {
    if (!mounted) return;
    final prefs = await ref.read(repositoryProvider).readPrefs();
    if (prefs['lockBio'] != '1' || !await AppLock.biometricsAvailable()) return;
    if (mounted) setState(() => bio = true);
    if (!mounted) return;
    if (await AppLock.biometric(context.s.unlockReason)) widget.onUnlocked();
  }

  Future<void> _key(String k) async {
    HapticFeedback.selectionClick();
    setState(() {
      wrong = false;
      pin = k == '⌫' ? (pin.isEmpty ? '' : pin.substring(0, pin.length - 1)) : (pin.length < 8 ? pin + k : pin);
    });
    if (pin.length >= 4 && await AppLock.check(ref.read(repositoryProvider), pin)) {
      widget.onUnlocked();
    } else if (pin.length == 8) {
      setState(() {
        wrong = true;
        pin = '';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final a = context.accent;
    return Material(
      color: T.bg,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.lock_rounded, size: 40, color: a.color),
                const SizedBox(height: 12),
                Text(s.enterPin, style: T.tx(20, FontWeight.w800, T.text)),
                const SizedBox(height: 16),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var i = 0; i < (pin.length < 4 ? 4 : pin.length); i++)
                    Container(
                      width: 14,
                      height: 14,
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(shape: BoxShape.circle, color: i < pin.length ? a.color : T.surf3),
                    ),
                ]),
                SizedBox(height: 28, child: wrong ? Center(child: Text(s.wrongPin, style: T.tx(13, FontWeight.w700, T.expense))) : null),
                PinPad(onKey: _key, bioIcon: bio ? _tryBio : null),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Teclado numérico del PIN.
class PinPad extends StatelessWidget {
  final ValueChanged<String> onKey;
  final VoidCallback? bioIcon;
  const PinPad({super.key, required this.onKey, this.bioIcon});

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    Widget key(String k) => Padding(
          padding: const EdgeInsets.all(6),
          child: Material(
            color: T.surf2,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onKey(k),
              child: SizedBox(
                width: 72,
                height: 72,
                child: Center(
                  child: k == '⌫'
                      ? Icon(Icons.backspace_outlined, color: T.text, semanticLabel: s.delete)
                      : Text(k, style: T.tx(26, FontWeight.w700, T.text)),
                ),
              ),
            ),
          ),
        );
    return Column(children: [
      for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']]) Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (final k in row) key(k)]),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        SizedBox(
          width: 84,
          height: 84,
          child: bioIcon == null ? null : IconButton(tooltip: s.useBiometrics, onPressed: bioIcon, icon: const Icon(Icons.fingerprint_rounded, size: 36)),
        ),
        key('0'),
        key('⌫'),
      ]),
    ]);
  }
}

/// Elegir un PIN nuevo (dos veces). Devuelve el PIN o null.
Future<String?> askNewPin(BuildContext context) => Navigator.push<String>(context, appPageRoute(builder: (_) => const _NewPinPage()));

class _NewPinPage extends StatefulWidget {
  const _NewPinPage();

  @override
  State<_NewPinPage> createState() => _NewPinPageState();
}

class _NewPinPageState extends State<_NewPinPage> {
  String first = '', pin = '';
  bool confirming = false, mismatch = false;

  void _key(String k) {
    setState(() {
      mismatch = false;
      pin = k == '⌫' ? (pin.isEmpty ? '' : pin.substring(0, pin.length - 1)) : (pin.length < 8 ? pin + k : pin);
    });
  }

  void _next() {
    if (pin.length < 4) return;
    if (!confirming) {
      setState(() {
        first = pin;
        pin = '';
        confirming = true;
      });
    } else if (pin == first) {
      Navigator.pop(context, pin);
    } else {
      setState(() {
        mismatch = true;
        confirming = false;
        first = '';
        pin = '';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final a = context.accent;
    return Scaffold(
      appBar: AppBar(backgroundColor: T.bg, title: Text(s.setPin, style: T.tx(20, FontWeight.w800, T.text))),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(confirming ? s.repeatPin : s.newPinHint, textAlign: TextAlign.center, style: T.tx(16, FontWeight.w700, T.text)),
            const SizedBox(height: 16),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < (pin.length < 4 ? 4 : pin.length); i++)
                Container(
                  width: 14,
                  height: 14,
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: i < pin.length ? a.color : T.surf3),
                ),
            ]),
            SizedBox(height: 28, child: mismatch ? Center(child: Text(s.pinMismatch, style: T.tx(13, FontWeight.w700, T.expense))) : null),
            PinPad(onKey: _key),
            const SizedBox(height: 12),
            FilledButton(onPressed: pin.length >= 4 ? _next : null, child: Text(confirming ? s.save : s.next)),
            const SizedBox(height: 12),
            Text(s.pinWarning, textAlign: TextAlign.center, style: T.tx(12, FontWeight.w500, T.textDim)),
          ]),
        ),
      ),
    );
  }
}

/// Más → Seguridad: activar el bloqueo (pide un PIN), huella y cambiar el PIN.
class SecurityPanel extends ConsumerStatefulWidget {
  const SecurityPanel({super.key});

  @override
  ConsumerState<SecurityPanel> createState() => _SecurityPanelState();
}

class _SecurityPanelState extends ConsumerState<SecurityPanel> {
  bool bioAvailable = false;
  bool bio = false;

  @override
  void initState() {
    super.initState();
    final repo = ref.read(repositoryProvider);
    () async {
      final av = await AppLock.biometricsAvailable();
      final p = await repo.readPrefs();
      if (mounted) {
        setState(() {
          bioAvailable = av;
          bio = p['lockBio'] == '1';
        });
      }
    }();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final repo = ref.read(repositoryProvider);
    final on = ref.watch(settingsProvider.select((x) => x.lock));
    return Panel(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(children: [
        SwitchListTile(
          secondary: Icon(Icons.lock_rounded, color: T.textDim),
          title: Text(s.lockApp, style: T.tx(15, FontWeight.w600, T.text)),
          subtitle: Text(s.lockAppSub, style: T.tx(12, FontWeight.w500, T.textDim)),
          value: on,
          onChanged: (v) async {
            if (v) {
              final pin = await askNewPin(context);
              if (pin == null) return;
              await AppLock.setPin(repo, pin);
            }
            await ref.read(settingsProvider.notifier).setLock(v);
          },
        ),
        if (on && bioAvailable)
          SwitchListTile(
            secondary: Icon(Icons.fingerprint_rounded, color: T.textDim),
            title: Text(s.useBiometrics, style: T.tx(15, FontWeight.w600, T.text)),
            value: bio,
            onChanged: (v) async {
              await repo.setPref('lockBio', v ? '1' : '0');
              setState(() => bio = v);
            },
          ),
        if (on)
          ListTile(
            leading: Icon(Icons.pin_rounded, color: T.textDim),
            title: Text(s.changePin, style: T.tx(15, FontWeight.w600, T.text)),
            onTap: () async {
              final pin = await askNewPin(context);
              if (pin != null) await AppLock.setPin(repo, pin);
            },
          ),
      ]),
    );
  }
}
