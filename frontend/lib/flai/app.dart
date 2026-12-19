import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../design/tga_background_layer.dart';
import '../design/tga_design.dart';
import '../harness/ui_customization.dart';
import '../services/persona_store.dart';
import '../ui/i18n/tga_strings.dart';
import '../ui/system_ui.dart';
import '../ui/update_gate.dart';
import '../ui/widgets/tga_deer_pet.dart';
import 'core/secure_auth_storage.dart';
import 'core/theme/flai_theme.dart';
import 'core/theme/tangram_palette.dart';
import 'providers/persistent_storage_provider.dart';
import 'providers/storage_provider.dart';
import 'app_config.dart';
import 'providers.dart';
import 'routing/app_router.dart';

class FlaiApp extends StatefulWidget {
  final AppScaffoldConfig config;

  const FlaiApp({super.key, required this.config});

  @override
  State<FlaiApp> createState() => _FlaiAppState();
}

class _FlaiAppState extends State<FlaiApp> {
  late final StorageProvider _storageProvider;
  late final GoRouter _router;
  late final SecureAuthStorage _authStorage;

  bool _isRestoringSession = true;
  StreamSubscription<({String? accessToken, String? refreshToken})>? _tokenSub;

  static final UiCustomizationConfig _fallbackUiConfig =
      UiCustomizationConfig.defaults();

  @override
  void initState() {
    super.initState();
    _storageProvider =
        widget.config.storageProvider ?? PersistentStorageProvider();
    _router = createAppRouter(config: widget.config);
    _authStorage = SecureAuthStorage();

    _listenToTokenChanges();
    _tryRestoreSession();
  }

  @override
  void dispose() {
    _tokenSub?.cancel();
    _router.dispose();
    super.dispose();
  }

  void _listenToTokenChanges() {
    _tokenSub = widget.config.authProvider.tokenChanges.listen((tokens) async {
      if (tokens.accessToken != null) {
        await _authStorage.saveTokens(
          accessToken: tokens.accessToken,
          refreshToken: tokens.refreshToken,
        );
        final user = widget.config.authProvider.currentUser;
        if (user != null) {
          await _authStorage.saveUser(user);
        }
      } else {
        await _authStorage.clear();
      }
    });
  }

  Future<void> _tryRestoreSession() async {
    try {
      final stored = await _authStorage.readTokens();
      if (stored != null) {
        final restored = await widget.config.authProvider.tryRestoreSession(
          stored.accessToken,
          stored.refreshToken,
        );
        if (!restored) {
          await _authStorage.clear();
        }
      }
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() {
          _isRestoringSession = false;
        });
      }
    }
  }

  FlaiThemeData _resolveTheme(ThemeMode mode, Brightness platformBrightness) {
    if (widget.config.theme != null) return widget.config.theme!;
    final bool dark =
        mode == ThemeMode.dark ||
        (mode == ThemeMode.system && platformBrightness == Brightness.dark);
    return dark ? TangramTheme.flaiThemeDark() : TangramTheme.flaiTheme();
  }

  UiCustomizationConfig _uiConfig(BuildContext context) {
    try {
      final UiCustomizationStore store = Provider.of<UiCustomizationStore>(
        context,
      );
      return store.apply(store.scope);
    } on Object {
      return _fallbackUiConfig;
    }
  }

  ThemeMode _resolveThemeMode(String themePref, UiSurfacePreset surface) {
    final ThemeMode personaMode = switch (themePref) {
      '深色' => ThemeMode.dark,
      '跟随系统' => ThemeMode.system,
      _ => ThemeMode.light,
    };
    if (personaMode != ThemeMode.system) return personaMode;
    final Brightness? forced = uiForcedBrightness(surface);
    if (forced == null) return ThemeMode.system;
    return forced == Brightness.dark ? ThemeMode.dark : ThemeMode.light;
  }

  @override
  Widget build(BuildContext context) {
    final PersonaStore persona = context.watch<PersonaStore>();
    final UiCustomizationConfig uiConfig = _uiConfig(context);
    final ThemeMode mode = _resolveThemeMode(
      persona.themeMode,
      uiConfig.surfacePreset,
    );
    final Brightness platform = MediaQuery.platformBrightnessOf(context);
    final theme = _resolveTheme(mode, platform);

    applyTgaSystemUi(
      (mode == ThemeMode.dark ||
              (mode == ThemeMode.system && platform == Brightness.dark))
          ? Brightness.dark
          : Brightness.light,
    );

    final Locale locale = TgaL10n.localeOf(persona.language);

    if (_isRestoringSession) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: locale,
        localizationsDelegates: TgaL10n.delegates,
        supportedLocales: TgaL10n.supported,
        home: Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(
            child: CircularProgressIndicator(
              color: theme.colors.accent,
              strokeWidth: 1.5,
            ),
          ),
        ),
      );
    }

    return FlaiTheme(
      data: theme,
      child: FlaiProviders(
        authProvider: widget.config.authProvider,
        storageProvider: _storageProvider,
        aiProvider: widget.config.aiProvider,
        voiceProvider: widget.config.voiceProvider,
        child: MaterialApp.router(
          routerConfig: _router,
          title: widget.config.appTitle,
          debugShowCheckedModeBanner: false,

          theme: applyUiCustomizationTheme(TangramTheme.light(), uiConfig),
          darkTheme: applyUiCustomizationTheme(TangramTheme.dark(), uiConfig),
          themeMode: mode,
          locale: locale,
          localizationsDelegates: TgaL10n.delegates,
          supportedLocales: TgaL10n.supported,

          builder: (BuildContext ctx, Widget? child) {
            Tga.syncFrom(ctx);

            final MediaQueryData media = MediaQuery.of(ctx);
            final double textScale = uiEffectiveTextScale(
              media.textScaler.scale(1),
              uiConfig.fontScale,
            );
            return MediaQuery(
              data: media.copyWith(textScaler: TextScaler.linear(textScale)),
              child: Stack(
                children: <Widget>[
                  const Positioned.fill(child: TgaBackgroundLayer()),
                  // TgaUpdateGate 必须位于 Navigator 之下，否则其异步弹窗
                  // 拿不到 NavigatorState（Navigator.of 返回 null）。
                  Positioned.fill(
                    child: TgaUpdateGate(
                      navigatorKey: _router.routerDelegate.navigatorKey,
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),

                  Positioned.fill(
                    child: TgaDeerPet(
                      navigatorKey: _router.routerDelegate.navigatorKey,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
