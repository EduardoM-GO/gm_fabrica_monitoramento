import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'src/core/services/kiosk_wakelock_service.dart';
import 'src/core/supabase/supabase_bootstrap.dart';
import 'src/core/themes/app_theme.dart';
import 'src/data/local/app_database.dart';
import 'src/data/remote/supabase_catalog_datasource.dart';
import 'src/data/services/audio_service.dart';
import 'src/data/services/database_backup_service.dart';
import 'src/data/websocket/websocket_service.dart';
import 'src/data/websocket/websocket_service_impl.dart';
import 'src/features/auth/ui/views/kiosk_login_view.dart';
import 'src/features/dashboard/ui/views/dashboard_view.dart';
import 'src/features/freezer/data/freezer_repository.dart';
import 'src/features/freezer/domain/engine/freezer_adaptive_engine.dart';
import 'src/features/freezer/ui/view_models/freezer_monitoring_view_model.dart';
import 'src/features/production/data/production_repository.dart';
import 'src/features/production/ui/view_models/egg_count_view_model.dart';
import 'src/features/settings/ui/view_models/settings_view_model.dart';
import 'src/features/splash/ui/views/kiosk_splash_view.dart';

/// Entry point of the factory monitoring application.
/// Configures dependency injection and sets up UI, Data, and Domain layers
/// with Feature-First + Signals + Drift SQLite + Supabase Catalog architecture.
void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Keep screen permanently awake across all screens (Splash, Login, Dashboard)
  await KioskWakeLockService.ensureAlwaysAwake();

  // Lock to landscape orientation for factory wall-mount kiosk (Samsung Galaxy A05)
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // Immersive sticky fullscreen mode hides status and navigation bars permanently
  await SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.immersiveSticky,
    overlays: [],
  );
  await SystemChrome.setSystemUIChangeCallback((
    systemOverlaysAreVisible,
  ) async {
    if (systemOverlaysAreVisible) {
      await Future<void>.delayed(const Duration(seconds: 1));
      await SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.immersiveSticky,
        overlays: [],
      );
    }
  });

  // Transparent system overlays for edge-to-edge layout
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  // 0. Supabase Backend Bootstrap (Products + Cost Centers / Freezers)
  final isSupabaseReady = await bootstrapSupabase();
  final CatalogRemoteDatasource catalogRemote = SupabaseCatalogDatasource();

  // 1. Data Layer: Local Database (Drift SQLite) & Backup Service
  final database = AppDatabase();
  final backupService = DatabaseBackupService(database: database);

  // 2. Audio Feedback Service (RAM WAV / Asset Pool)
  final audioService = AudioService();

  // 3. Hardware Pipeline (ESP32 WebSocket + Auto-Discovery)
  late final SettingsViewModel settingsViewModel;
  final WebsocketService wsService = WebsocketServiceImpl(
    onHostDiscovered: (host, port) {
      settingsViewModel.onHostDiscovered(host, port);
    },
  );

  settingsViewModel = SettingsViewModel(
    wsService: wsService,
    audioService: audioService,
    backupService: backupService,
  );
  // Inicia conexão assíncrona usando IP salvo ou padrão (192.168.0.58:81)
  unawaited(settingsViewModel.initAndConnect());

  // 4. Data Layer: Repositories (Hot Path 0ms + Warm Path Drift Buffer + Supabase Sync)
  final productionRepo = ProductionRepository(
    database.productionDao,
    wsService,
    remoteDatasource: catalogRemote,
  );
  // Aguarda restauração do lote ativo do dia no SQLite local para que o app
  // abra diretamente na produção em andamento (sem exibir como pausado/em repouso)
  await productionRepo.ready;

  final freezerRepo = FreezerRepository(
    freezerDao: database.freezerDao,
    wsService: wsService,
    productionRepo: productionRepo,
    engine: const FreezerAdaptiveEngine(),
    remoteDatasource: catalogRemote,
    doorCriticalSeconds: settingsViewModel.doorCriticalSeconds,
    inspectionThresholdSeconds:
        settingsViewModel.doorInspectionThresholdSeconds,
  );
  // Aguarda restauração dos ciclos ativos de resfriamento dos freezers no SQLite/SharedPreferences
  // para que o status ("CRISTALIZANDO", "LOTE PRONTO", etc.) e o tempo decorrido permaneçam ao reabrir o app
  await freezerRepo.ready;

  // Inscreve no Supabase Realtime para atualizar produtos, metas de campanha e freezers ao vivo
  if (isSupabaseReady) {
    catalogRemote.subscribeRealtime(
      onProductsChanged: () {
        productionRepo.refreshProductsFromSupabase();
        productionRepo.refreshProductionTargetsFromSupabase();
      },
      onProductionOrdersChanged: () {
        productionRepo.refreshProductionOrdersFromSupabase();
      },
      onCampaignTargetsChanged: () {
        productionRepo.refreshProductionTargetsFromSupabase();
      },
      onEquipmentsChanged: () {
        freezerRepo.refreshEquipmentsAndBindingsFromSupabase();
      },
      onBindingsChanged: () {
        freezerRepo.refreshEquipmentsAndBindingsFromSupabase();
      },
    );
  }

  // 5. UI Layer: Feature ViewModels (100% Signals-based)
  final eggCountViewModel = EggCountViewModel(
    productionRepo,
    audioService: audioService,
  );
  final freezerMonitoringViewModel = FreezerMonitoringViewModel(
    freezerRepo,
    audioService: audioService,
  );

  runApp(
    MultiProvider(
      providers: [
        Provider<AppDatabase>.value(value: database),
        Provider<DatabaseBackupService>.value(value: backupService),
        Provider<CatalogRemoteDatasource>.value(value: catalogRemote),
        Provider<WebsocketService>.value(value: wsService),
        Provider<AudioService>.value(value: audioService),
        Provider<ProductionRepository>.value(value: productionRepo),
        Provider<FreezerRepository>.value(value: freezerRepo),
        Provider<SettingsViewModel>.value(value: settingsViewModel),
        Provider<EggCountViewModel>.value(value: eggCountViewModel),
        Provider<FreezerMonitoringViewModel>.value(
          value: freezerMonitoringViewModel,
        ),
      ],
      child: FactoryMonitoringApp(
        requireSupabaseAuth: isSupabaseReady,
        skipSplashIfActiveBatch:
            productionRepo.currentActiveBatch != null ||
            freezerRepo.currentFreezers.values.any(
              (f) => f.activeCycleId != null,
            ),
      ),
    ),
  );
}

class FactoryMonitoringApp extends StatefulWidget {
  final bool requireSupabaseAuth;
  final bool skipSplashIfActiveBatch;
  final Duration splashDuration;

  const FactoryMonitoringApp({
    super.key,
    this.requireSupabaseAuth = false,
    this.skipSplashIfActiveBatch = false,
    this.splashDuration = const Duration(milliseconds: 1800),
  });

  @override
  State<FactoryMonitoringApp> createState() => _FactoryMonitoringAppState();
}

class _FactoryMonitoringAppState extends State<FactoryMonitoringApp>
    with WidgetsBindingObserver {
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
    final prodRepo = context.read<ProductionRepository>();
    final freezerRepo = context.read<FreezerRepository>();
    if (state == AppLifecycleState.resumed) {
      KioskWakeLockService.ensureAlwaysAwake();
      prodRepo.onAppLifecycleStateChanged(isResumed: true);
      freezerRepo.onAppLifecycleStateChanged(isResumed: true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      prodRepo.onAppLifecycleStateChanged(isResumed: false);
      freezerRepo.onAppLifecycleStateChanged(isResumed: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final targetScreen = widget.requireSupabaseAuth
        ? const _KioskAuthGate()
        : const DashboardView();

    final effectiveSplashDuration = widget.skipSplashIfActiveBatch
        ? Duration.zero
        : widget.splashDuration;

    return MaterialApp(
      title: 'G&M Fábrica - Monitoramento',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: KioskSplashView(
        duration: effectiveSplashDuration,
        nextChild: targetScreen,
      ),
    );
  }
}

final class _KioskAuthGate extends StatefulWidget {
  const _KioskAuthGate();

  @override
  State<_KioskAuthGate> createState() => _KioskAuthGateState();
}

class _KioskAuthGateState extends State<_KioskAuthGate> {
  StreamSubscription<AuthState>? _authSub;

  @override
  void initState() {
    super.initState();
    final client = supabaseOrNull;
    _authSub = client?.auth.onAuthStateChange.listen((data) {
      if (!mounted) return;
      setState(() {});
      if (data.session != null) {
        _syncCatalogOnLogin();
      }
    });
  }

  void _syncCatalogOnLogin() {
    if (!mounted) return;
    final prodRepo = context.read<ProductionRepository>();
    final freezerRepo = context.read<FreezerRepository>();
    final remote = context.read<CatalogRemoteDatasource>();

    prodRepo.refreshProductsFromSupabase();
    prodRepo.refreshProductionOrdersFromSupabase();
    prodRepo.refreshProductionTargetsFromSupabase();
    freezerRepo.refreshEquipmentsAndBindingsFromSupabase();
    remote.subscribeRealtime(
      onProductsChanged: () {
        prodRepo.refreshProductsFromSupabase();
        prodRepo.refreshProductionTargetsFromSupabase();
      },
      onProductionOrdersChanged: () =>
          prodRepo.refreshProductionOrdersFromSupabase(),
      onCampaignTargetsChanged: () =>
          prodRepo.refreshProductionTargetsFromSupabase(),
      onEquipmentsChanged: () =>
          freezerRepo.refreshEquipmentsAndBindingsFromSupabase(),
      onBindingsChanged: () =>
          freezerRepo.refreshEquipmentsAndBindingsFromSupabase(),
    );
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = supabaseOrNull?.auth.currentSession;
    if (session == null) {
      return KioskLoginView(
        onAuthenticated: () {
          if (mounted) {
            setState(() {});
            _syncCatalogOnLogin();
          }
        },
      );
    }
    return const DashboardView();
  }
}
