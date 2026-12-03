import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/config/theme.dart';
import 'core/routing/app_router.dart';
import 'features/groups/application/group_providers.dart';

/// Root application widget configuring routing, theme, and localization.
///
/// On start and whenever the app comes back to the foreground it sends what
/// is waiting in the outbox and fetches the latest data from the server.
class SplitBillApp extends ConsumerStatefulWidget {
  const SplitBillApp({super.key});

  @override
  ConsumerState<SplitBillApp> createState() => _SplitBillAppState();
}

class _SplitBillAppState extends ConsumerState<SplitBillApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(_sync);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }

  /// Offline is not an error here: the views show "Offline".
  Future<void> _sync() => ref.read(groupActionsProvider).refresh();

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Split Bill',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      // The receipt-on-paper design is light only.
      themeMode: ThemeMode.light,
      // Android's stretch at the end of a list squashes the receipt text;
      // the lists just stop instead. Pull-to-refresh still works.
      scrollBehavior: const _NoStretchScrollBehavior(),
      routerConfig: appRouter,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('cs', 'CZ'), Locale('en', 'US')],
    );
  }
}

/// Material scrolling without the overscroll stretch (or glow).
class _NoStretchScrollBehavior extends MaterialScrollBehavior {
  const _NoStretchScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}
