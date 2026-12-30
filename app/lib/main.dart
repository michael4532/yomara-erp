import 'package:yomara_erp/ui/widgets/auto_update.dart';
import 'package:flutter_quill/flutter_quill.dart' show FlutterQuillLocalizations;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'core/app_navigator.dart';
import 'core/deep_links.dart';
import 'core/local_db.dart';
import 'core/perf.dart';
import 'ui/widgets/mouse_scroll.dart';
import 'core/secure_store.dart';
import 'i18n/i18n.dart';
import 'state/session.dart';
import 'ui/screens/boot_screen.dart';
import 'ui/screens/intro_screen.dart';
import 'ui/screens/login_screen.dart';
import 'ui/screens/two_factor_screen.dart';
import 'ui/screens/first_password_screen.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/widgets/popup_guard.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Écran qui ne s'affiche pas : au lieu d'une zone grise muette, le message d'erreur (à envoyer au support)
  ErrorWidget.builder = (details) => Material(
        color: const Color(0xFFFFF4F2),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText(
            'Cet écran n\'a pas pu s\'afficher. Faites une capture et envoyez-la au support.\n\n${details.exceptionAsString()}\n\n${(details.stack?.toString() ?? '').split('\n').take(12).join('\n')}',
            style: const TextStyle(color: Color(0xFFB3261E), fontSize: 13),
          ),
        ),
      );
  await initializeDateFormatting('fr');
  await SecureStore.init(); // coffre du système : jeton et clé de chiffrement des données locales
  try {
    await LocalDb.init();
  } catch (e) {
    // Base locale verrouillée (application déjà ouverte) ou illisible : on le dit au lieu de rester bloqué
    runApp(_StartError('$e'));
    return;
  }
  ThemePrefs.load(LocalDb.meta.get('theme_mode'));
  Perf.start();
  // Langue : choix mémorisé sur l'appareil, sinon langue du système (français par défaut)
  final device = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  await I18n.use((LocalDb.meta.get('lang') as String?) ?? (I18n.languages.containsKey(device) ? device : 'fr'));

  final session = Session();
  try {
    await session.restore();
  } catch (e) {
    runApp(_StartError('$e'));
    return;
  }

  DeepLinks.init(); // lien « Ouvrir dans l'application » d'une réunion
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider.value(value: session.sync),
      ],
      child: const YomaraErpApp(),
    ),
  );
}

class YomaraErpApp extends StatelessWidget {
  const YomaraErpApp({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemePrefs.mode,
      builder: (context, themeMode, _) => ValueListenableBuilder<String>(
      valueListenable: I18n.current,
      builder: (context, lang, _) => ValueListenableBuilder<bool>(
      valueListenable: Perf.light,
      builder: (context, light, _) => MaterialApp(
      key: ValueKey(lang),
      navigatorKey: appNavigatorKey,
      navigatorObservers: [PopupGuardObserver()],
      builder: (context, child) {
        final app = AutoUpdate(child: child ?? const SizedBox.shrink());
        // Mode léger (ordinateur modeste) : pas d'animations
        return Stack(children: [
          light ? MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: app) : app,
          const LightModeSuggestion(),
        ]);
      },
      title: (session.bootstrap?['app']?['name'] as String?) ?? 'Yomara ERP',
      debugShowCheckedModeBanner: false,
      // Souris sur ordinateur : molette et glissement pour les zones qui défilent de gauche à droite
      scrollBehavior: const YScrollBehavior(),
      theme: light ? lightMode(buildTheme(Brightness.light)) : buildTheme(Brightness.light),
      darkTheme: light ? lightMode(buildTheme(Brightness.dark)) : buildTheme(Brightness.dark),
      themeMode: themeMode,
      locale: Locale(lang),
      supportedLocales: const [Locale('fr'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        FlutterQuillLocalizations.delegate,
      ],
      // Application installée, premier lancement : présentation avant la connexion (le site web a déjà sa vitrine)
      home: session.passwordChange
          ? const FirstPasswordScreen()
          : session.twoFactorSetup
          ? const TwoFactorSetupScreen(forced: true)
          : (session.isLoggedIn ? _ShellWithBoot(preparing: session.preparing) : const _Entry()),
      ),
      ),
      ),
    );
  }
}

/// Le tableau de bord se construit derrière l'écran de démarrage, puis apparaît en fondu, déjà prêt.
class _ShellWithBoot extends StatefulWidget {
  const _ShellWithBoot({required this.preparing});

  final bool preparing;

  @override
  State<_ShellWithBoot> createState() => _ShellWithBootState();
}

class _ShellWithBootState extends State<_ShellWithBoot> {
  late bool _boot = widget.preparing;

  @override
  void didUpdateWidget(covariant _ShellWithBoot old) {
    super.didUpdateWidget(old);
    if (widget.preparing && !_boot) setState(() => _boot = true);
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        const Positioned.fill(child: AppShell()),
        if (_boot)
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !widget.preparing,
              child: AnimatedOpacity(
                opacity: widget.preparing ? 1 : 0,
                duration: const Duration(milliseconds: 450),
                curve: Curves.easeOut,
                onEnd: () {
                  if (!widget.preparing && mounted) setState(() => _boot = false);
                },
                child: const BootScreen(),
              ),
            ),
          ),
      ]);
}

/// Avant la connexion : présentation au premier lancement de l'application installée, puis l'écran de connexion.
class _Entry extends StatefulWidget {
  const _Entry();

  @override
  State<_Entry> createState() => _EntryState();
}

class _EntryState extends State<_Entry> {
  // Le site web a déjà sa vitrine : la présentation ne concerne que l'application installée
  bool _intro = !kIsWeb && !IntroScreen.seen;
  bool _register = false;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 420),
        child: _intro
            ? IntroScreen(key: const ValueKey('intro'), onDone: (register) => setState(() => (_intro = false, _register = register)))
            : LoginScreen(key: const ValueKey('login'), startRegister: _register),
      );
}

/// Écran affiché quand l'application ne peut pas démarrer (souvent : déjà ouverte dans une autre fenêtre).
class _StartError extends StatelessWidget {
  const _StartError(this.detail);
  final String detail;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.lock_clock_outlined, size: 48),
                const SizedBox(height: 16),
                const Text('Yomara ERP ne peut pas ouvrir ses données', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700), textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(
                    detail.contains('errno = 24') || detail.contains('Too many open files')
                        ? "Le système limite le nombre de fichiers que l'application peut ouvrir. Installez la dernière version de Yomara ERP, puis relancez-la."
                        : "L'application est peut-être déjà ouverte dans une autre fenêtre. Fermez-la, puis relancez Yomara ERP.",
                    textAlign: TextAlign.center),
                const SizedBox(height: 12),
                SelectableText(detail, style: const TextStyle(fontSize: 12, color: Colors.grey), textAlign: TextAlign.center),
              ]),
            ),
          ),
        ),
      );
}

/// Thème du mode léger : changements d'écran instantanés, sans effet d'onde.
ThemeData lightMode(ThemeData t) => t.copyWith(
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.windows: _NoTransition(),
        TargetPlatform.linux: _NoTransition(),
        TargetPlatform.macOS: _NoTransition(),
        TargetPlatform.android: _NoTransition(),
        TargetPlatform.iOS: _NoTransition(),
        TargetPlatform.fuchsia: _NoTransition(),
      }),
      splashFactory: NoSplash.splashFactory,
    );

class _NoTransition extends PageTransitionsBuilder {
  const _NoTransition();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) => child;
}

/// Bandeau proposé une fois quand l'application saccade sur cet appareil.
class LightModeSuggestion extends StatelessWidget {
  const LightModeSuggestion({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: Perf.suggestLight,
        builder: (context, show, _) => !show
            ? const SizedBox.shrink()
            : Positioned(
                left: 16,
                bottom: 16,
                child: SafeArea(
                  child: Material(
                    elevation: 8,
                    borderRadius: BorderRadius.circular(16),
                    color: const Color(0xFF0B1B3F),
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 420),
                      padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        const Row(children: [
                          Icon(Icons.speed, color: Color(0xFFFFC21A)),
                          SizedBox(width: 10),
                          Expanded(child: Text('L\'application manque de fluidité sur cet ordinateur', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
                        ]),
                        const SizedBox(height: 6),
                        const Text('Le mode léger retire les animations et espace les synchronisations. Vous pourrez le désactiver dans Paramètres › Performances.',
                            style: TextStyle(color: Color(0xFFB9C3D9), fontSize: 13)),
                        const SizedBox(height: 8),
                        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                          TextButton(onPressed: () => Perf.setLight(false), child: const Text('Non merci', style: TextStyle(color: Color(0xFFB9C3D9)))),
                          const SizedBox(width: 6),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFFC21A), foregroundColor: const Color(0xFF0B1B3F)),
                            onPressed: () => Perf.setLight(true),
                            child: const Text('Activer le mode léger'),
                          ),
                        ]),
                      ]),
                    ),
                  ),
                ),
              ),
      );
}
