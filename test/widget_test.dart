import 'dart:async';

import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_breakpoints.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_motion.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_theme.dart';
import 'package:gm_fabrica_monitoramento/src/core/utils/time_formatter.dart';
import 'package:gm_fabrica_monitoramento/src/core/widgets/kiosk_clock_display.dart';
import 'package:gm_fabrica_monitoramento/src/core/widgets/status_badge.dart';
import 'package:gm_fabrica_monitoramento/src/data/local/app_database.dart';
import 'package:gm_fabrica_monitoramento/src/data/remote/supabase_catalog_datasource.dart';
import 'package:gm_fabrica_monitoramento/src/data/services/audio_service.dart';
import 'package:gm_fabrica_monitoramento/src/data/websocket/enum/ws_connection_state_enum.dart';
import 'package:gm_fabrica_monitoramento/src/data/websocket/raw_data/base_raw_data.dart';
import 'package:gm_fabrica_monitoramento/src/data/websocket/raw_data/enum/type_raw_data_enum.dart';
import 'package:gm_fabrica_monitoramento/src/data/websocket/raw_data/hit_raw_data.dart';
import 'package:gm_fabrica_monitoramento/src/data/websocket/websocket_service.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/freezer_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/kiosk_production_target_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/product_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/production_order_model.dart';
import 'package:gm_fabrica_monitoramento/src/features/dashboard/ui/views/dashboard_view.dart';
import 'package:gm_fabrica_monitoramento/src/features/freezer/data/freezer_repository.dart';
import 'package:gm_fabrica_monitoramento/src/features/freezer/domain/engine/freezer_adaptive_engine.dart';
import 'package:gm_fabrica_monitoramento/src/features/freezer/ui/view_models/freezer_monitoring_view_model.dart';
import 'package:gm_fabrica_monitoramento/src/features/freezer/ui/views/freezer_monitoring_card.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/data/production_repository.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/view_models/egg_count_view_model.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/views/egg_count_card.dart';
import 'package:gm_fabrica_monitoramento/src/features/settings/ui/view_models/settings_view_model.dart';
import 'package:gm_fabrica_monitoramento/src/features/settings/ui/views/settings_dialog.dart';
import 'package:gm_fabrica_monitoramento/src/features/splash/ui/views/kiosk_splash_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class WidgetTestFakeWs implements WebsocketService {
  final rawDataController = StreamController<BaseRawData>.broadcast();
  final stateController = StreamController<WsConnectionStateEnum>.broadcast();
  final errorController = StreamController<String?>.broadcast();

  @override
  Stream<WsConnectionStateEnum> get connectionStateStream =>
      stateController.stream;

  @override
  Stream<String?> get errorStream => errorController.stream;

  @override
  Stream<BaseRawData> get rawDataStream => rawDataController.stream;

  @override
  Future<void> connect(String host, int port) async {
    stateController.add(WsConnectionStateEnum.connected);
  }

  @override
  Future<void> disconnect() async {
    stateController.add(WsConnectionStateEnum.disconnected);
  }

  @override
  Future<void> dispose() async {
    await rawDataController.close();
    await stateController.close();
    await errorController.close();
  }
}

final class FakeSupabaseCatalogDatasource implements CatalogRemoteDatasource {
  final List<ProductModel> remoteProducts;
  final List<ProductionOrderModel> remoteProductionOrders;
  final List<ProductionOrderModel> historicalProductionOrders;
  final List<KioskProductionTargetModel> remoteCampaignTargets;
  final List<EquipmentModel> remoteEquipments;
  final List<FreezerSensorBindingModel> savedBindings;
  final Map<String, ({int actualQty, int scrapQty, bool markInProgress})>
  updatedOrderProgress = {};
  String? lastRequestedCampaignPlanId;

  FakeSupabaseCatalogDatasource({
    required this.remoteProducts,
    required this.remoteEquipments,
    this.remoteProductionOrders = const [],
    this.historicalProductionOrders = const [],
    this.remoteCampaignTargets = const [],
    List<FreezerSensorBindingModel>? initialBindings,
  }) : savedBindings = List<FreezerSensorBindingModel>.from(
         initialBindings ?? const [],
       );

  @override
  bool get isAuthenticated => true;

  @override
  String? get currentUserEmail => 'producao@gmchocolatesfinos.com.br';

  @override
  Future<List<ProductModel>> fetchActiveProducts() async => remoteProducts;

  @override
  Future<List<ProductionOrderModel>> fetchActiveProductionOrders() async =>
      remoteProductionOrders;

  @override
  Future<List<KioskProductionTargetModel>> fetchKioskProductionTargets({
    String? linkedCampaignPlanId,
  }) async {
    if (linkedCampaignPlanId != null && linkedCampaignPlanId.isNotEmpty) {
      lastRequestedCampaignPlanId = linkedCampaignPlanId;
      final matched = remoteCampaignTargets
          .where((t) => t.campaignPlanId == linkedCampaignPlanId)
          .toList();
      if (matched.isNotEmpty) return matched;
    }
    return remoteCampaignTargets;
  }

  @override
  Future<KioskProductionTargetModel?> fetchProductProductionTarget({
    required String productId,
    String? recipeId,
    String? linkedCampaignPlanId,
  }) async {
    if (linkedCampaignPlanId != null && linkedCampaignPlanId.isNotEmpty) {
      lastRequestedCampaignPlanId = linkedCampaignPlanId;
    }
    for (final t in remoteCampaignTargets) {
      if (t.productId == productId &&
          (recipeId == null || t.recipeId == recipeId) &&
          (linkedCampaignPlanId == null ||
              linkedCampaignPlanId.isEmpty ||
              t.campaignPlanId == linkedCampaignPlanId)) {
        return t;
      }
    }
    return null;
  }

  @override
  Future<ProductionOrderModel?> fetchLatestPreviousOrderWithProduction({
    required String productId,
    String? excludeOrderId,
  }) async {
    final all = [...historicalProductionOrders, ...remoteProductionOrders];
    for (final o in all) {
      if (o.product.id != productId) continue;
      if (excludeOrderId != null && o.id == excludeOrderId) continue;
      if (o.actualQty > 0) return o;
    }
    return null;
  }

  @override
  Future<void> updateProductionOrderProgress({
    required String orderId,
    required int actualQty,
    required int scrapQty,
    bool markInProgress = false,
  }) async {
    updatedOrderProgress[orderId] = (
      actualQty: actualQty,
      scrapQty: scrapQty,
      markInProgress: markInProgress,
    );
  }

  @override
  Future<List<EquipmentModel>> fetchEquipments() async => remoteEquipments;

  @override
  Future<List<FreezerSensorBindingModel>> fetchFreezerSensorBindings() async =>
      savedBindings;

  @override
  Future<void> upsertFreezerSensorBinding(
    FreezerSensorBindingModel binding,
  ) async {
    savedBindings.removeWhere((b) => b.sensorKey == binding.sensorKey);
    savedBindings.add(binding);
  }

  @override
  void subscribeRealtime({
    VoidCallback? onProductsChanged,
    VoidCallback? onProductionOrdersChanged,
    VoidCallback? onCampaignTargetsChanged,
    VoidCallback? onEquipmentsChanged,
    VoidCallback? onBindingsChanged,
  }) {}

  @override
  void dispose() {}
}

void main() {
  testWidgets(
    'Dashboard Kiosk 60/40 syncs Products & Equipments from Supabase, binds Freezers to Sensors and renders M3 components without overflow',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final fakeWs = WidgetTestFakeWs();
      final audioService = AudioService(isMuted: true);

      final fakeSupabaseCatalog = FakeSupabaseCatalogDatasource(
        remoteProducts: [
          ProductModel.fromSupabaseMap({
            'id': '11111111-1111-4111-8111-111111111111',
            'name': 'Ovo Ao Leite 250g',
            'category': 'ovos',
            'is_active': true,
          }),
          ProductModel.fromSupabaseMap({
            'id': '22222222-2222-4222-8222-222222222222',
            'name': 'Casca Trufada 500g',
            'category': 'cascas',
            'is_active': true,
          }),
        ],
        remoteEquipments: [
          EquipmentModel.fromSupabaseMap({
            'id': '24000000-0000-4000-8000-000000000001',
            'name': 'Freezer 1',
            'type': 'equipamento',
            'is_active': true,
          }),
          EquipmentModel.fromSupabaseMap({
            'id': '24000000-0000-4000-8000-000000000002',
            'name': 'Freezer Horizontal 500L',
            'type': 'equipamento',
            'is_active': true,
          }),
        ],
      );

      final settingsViewModel = SettingsViewModel(
        wsService: fakeWs,
        audioService: audioService,
      );
      final productionRepo = ProductionRepository(
        db.productionDao,
        fakeWs,
        remoteDatasource: fakeSupabaseCatalog,
      );
      final freezerRepo = FreezerRepository(
        freezerDao: db.freezerDao,
        wsService: fakeWs,
        productionRepo: productionRepo,
        engine: const FreezerAdaptiveEngine(),
        remoteDatasource: fakeSupabaseCatalog,
      );

      final eggViewModel = EggCountViewModel(
        productionRepo,
        audioService: audioService,
      );
      final freezerViewModel = FreezerMonitoringViewModel(
        freezerRepo,
        audioService: audioService,
      );

      // Samsung Galaxy A05 Landscape (1600x720 physical, DPR 1.9)
      tester.view.physicalSize = const Size(1600, 720);
      tester.view.devicePixelRatio = 1.9;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: db),
            Provider<CatalogRemoteDatasource>.value(value: fakeSupabaseCatalog),
            Provider<WebsocketService>.value(value: fakeWs),
            Provider<AudioService>.value(value: audioService),
            Provider<ProductionRepository>.value(value: productionRepo),
            Provider<FreezerRepository>.value(value: freezerRepo),
            Provider<SettingsViewModel>.value(value: settingsViewModel),
            Provider<EggCountViewModel>.value(value: eggViewModel),
            Provider<FreezerMonitoringViewModel>.value(value: freezerViewModel),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const KioskSplashView(
              duration: Duration(milliseconds: 600),
              nextChild: DashboardView(),
            ),
          ),
        ),
      );

      // Verifica renderização inicial da Tela de Splash G&M Chocolates
      expect(find.text('G&M CHOCOLATES FINOS'), findsOneWidget);
      expect(find.byKey(const ValueKey('kiosk_splash_logo')), findsOneWidget);

      // Aguarda transição automática da Splash para o Dashboard Kiosk 60/40
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();

      // Verifica renderização do Kiosk 60/40 (EggCountCard + 2 Freezers + StatusBadges + SlidingCounterText + Relógio KioskClockDisplay)
      expect(find.byType(EggCountCard), findsOneWidget);
      expect(find.byType(FreezerMonitoringCard), findsNWidgets(2));
      expect(find.byType(SlidingCounterText), findsOneWidget);
      expect(find.byType(StatusBadge), findsWidgets);
      expect(find.byType(KioskClockDisplay), findsOneWidget);
      expect(
        TimeFormatter.formatKioskClock(DateTime(2026, 11, 24, 14, 35)),
        'Ter, 24/11 • 14:35',
      );

      // Verifica que os freezers vindos de cost_centers foram vinculados aos sensores f1 e f2
      expect(
        freezerViewModel.freezer1.value?.equipmentId,
        '24000000-0000-4000-8000-000000000001',
      );
      expect(
        freezerViewModel.freezer2.value?.equipmentId,
        '24000000-0000-4000-8000-000000000002',
      );
      expect(find.textContaining('FREEZER 1 • S1'), findsOneWidget);
      expect(
        find.textContaining('FREEZER HORIZONTAL 500L • S2'),
        findsOneWidget,
      );

      // Envia frame de telemetria completo (2 freezers + sala + contador)
      fakeWs.rawDataController.add(
        BaseRawData.fromJson({
          't': 'telem',
          'boot': 1,
          'rssi': -55,
          'freeHeap': 200000,
          'totalCount': 12,
          'f1': {'temp': 3.8, 'd': 0, 'ok': 1},
          'f2': {'temp': -18.4, 'd': 0, 'ok': 1},
          'room': {'temp': 20.5, 'h': 52.0},
        }),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('20.5 °C'), findsOneWidget);
      expect(find.textContaining('3.8 °C'), findsOneWidget);
      expect(find.textContaining('-18.4 °C'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 1. Abre o seletor de produto: verifica que filtra primeiramente pelos Ovos (OVOS selecionado por padrão)
      await tester.tap(find.text('INICIAR LOTE DE PRODUÇÃO'));
      await tester.pumpAndSettle();
      expect(find.text('SELECIONAR PRODUTO DO LOTE'), findsOneWidget);
      expect(find.byKey(const ValueKey('filter_chip_ovos')), findsOneWidget);
      expect(find.text('Ovo Ao Leite 250g'), findsOneWidget);
      expect(find.text('Casca Trufada 500g'), findsNothing);
      expect(tester.takeException(), isNull);

      final eggProduct = eggViewModel.availableProducts.value
          .firstWhere((p) => p.isEgg);
      expect(eggProduct.name, 'Ovo Ao Leite 250g');
      expect(eggProduct.unitWeightGrams, 250);
      expect(eggProduct.defaultBoxCapacity, 50);

      await tester.tap(find.text(eggProduct.name));
      await tester.pumpAndSettle();
      expect(find.text('LOTE ATIVO'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Abre o modal de Ajuste/Descarte e valida o Dropdown M3, os 2 botões rápidos e o campo de digitação
      await tester.tap(find.text('AJUSTAR CONTAGEM / QUEBRA'));
      await tester.pumpAndSettle();
      expect(find.text('AJUSTAR CONTAGEM / DESCARTE'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('adjustment_reason_dropdown')),
        findsOneWidget,
      );
      expect(find.text('-1 Ovo'), findsOneWidget);
      expect(find.text('-2 Ovos'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('discard_custom_qty_input')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // Digita quantidade manual (7 ovos quebrados) e confirma
      await tester.enterText(
        find.byKey(const ValueKey('discard_custom_qty_input')),
        '7',
      );
      await tester.tap(find.byKey(const ValueKey('discard_custom_qty_submit')));
      await tester.pumpAndSettle();
      expect(eggViewModel.dailyDiscardsCount.value, 7);
      expect(tester.takeException(), isNull);

      // 2.a Seleciona 'Correção manual' no Dropdown e verifica mudança para modo de Adição (+1 Ovo / +2 Ovos)
      await tester.tap(find.text('AJUSTAR CONTAGEM / QUEBRA'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('adjustment_reason_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Correção manual').last);
      await tester.pumpAndSettle();

      expect(find.text('+1 Ovo'), findsOneWidget);
      expect(find.text('+2 Ovos'), findsOneWidget);
      await tester.tap(find.text('+2 Ovos'));
      await tester.pumpAndSettle();
      expect(eggViewModel.currentBoxCount.value, 2);
      expect(
        find.byKey(const ValueKey('egg_last_hit_confirmation_badge')),
        findsOneWidget,
      );
      expect(
        find.textContaining('✓ +2 CONTADO • AGORA (0 → 2)'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // 2.b Verifica troca de produto com confirmação e encerramento com confirmação
      final cascaProduct = eggViewModel.availableProducts.value
          .firstWhere((p) => !p.isEgg);
      await tester.tap(find.byKey(const ValueKey('manage_active_batch_btn')));
      await tester.pumpAndSettle();
      expect(find.text('LOTE EM ANDAMENTO'), findsOneWidget);

      // Troca filtro para 'Todos' para visualizar produtos que não são ovos
      await tester.tap(find.byKey(const ValueKey('filter_chip_todos')));
      await tester.pumpAndSettle();
      expect(find.text(cascaProduct.name), findsOneWidget);

      // Toca em outro produto -> abre modal de confirmação de troca
      await tester.tap(find.text(cascaProduct.name));
      await tester.pumpAndSettle();
      expect(find.text('Trocar Produto em Produção?'), findsOneWidget);

      // Cancela troca -> mantém o ovo ativo
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(eggViewModel.activeBatch.value?.product.id, eggProduct.id);

      // Encerra o lote atual pelo botão dedicado com confirmação
      await tester.tap(find.byKey(const ValueKey('finish_active_batch_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Encerrar Produção do Dia?'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('confirm_finish_active_batch_btn')),
      );
      await tester.pumpAndSettle();
      expect(eggViewModel.hasActiveBatch.value, isFalse);
      expect(find.text('INICIAR LOTE DE PRODUÇÃO'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3. Valida o Card Enxuto do Freezer: Tempo Passado / Tempo Alvo (00:00 / 08:00), Porta Fechada e botão Reiniciar
      expect(find.byType(FreezerThermalCurvePanel), findsNWidgets(2));
      expect(find.text('PORTA FECHADA'), findsNWidgets(2));
      expect(find.text('00:00 / 08:00'), findsNWidgets(2));

      await tester.tap(find.byKey(const ValueKey('freezer_restart_f1')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('CRISTALIZANDO'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('freezer_mark_ready_f1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // 3.b Simula abertura de porta no Freezer 1 (subida de 3.8 °C -> 7.8 °C) e fechamento
      fakeWs.rawDataController.add(
        BaseRawData.fromJson({
          't': 'telem',
          'boot': 1,
          'rssi': -55,
          'freeHeap': 200000,
          'totalCount': 12,
          'f1': {'temp': 5.8, 'd': 1, 'ok': 1},
          'f2': {'temp': -18.4, 'd': 0, 'ok': 1},
          'room': {'temp': 20.5, 'h': 52.0},
        }),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('PORTA ABERTA'), findsWidgets);
      expect(find.textContaining('ABERTA HÁ 00:0'), findsOneWidget);
      expect(find.textContaining('Perda: +0.0 °C ▲'), findsOneWidget);

      // Porta fecha no pico de 7.8 °C (perdeu 2.0 °C desde os 5.8 °C da abertura; 0.0 °C recuperados no exato instante)
      fakeWs.rawDataController.add(
        BaseRawData.fromJson({
          't': 'telem',
          'boot': 1,
          'rssi': -55,
          'freeHeap': 200000,
          'totalCount': 12,
          'f1': {'temp': 7.8, 'd': 0, 'ok': 1},
          'f2': {'temp': -18.4, 'd': 0, 'ok': 1},
          'room': {'temp': 20.5, 'h': 52.0},
        }),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Recuperado: -0.0 / 2.0 °C ▼'), findsOneWidget);

      // Telemetria seguinte mostra temperatura caindo em tempo real para 6.4 °C (já recuperou -1.4 °C dos 2.0 °C)
      fakeWs.rawDataController.add(
        BaseRawData.fromJson({
          't': 'telem',
          'boot': 1,
          'rssi': -55,
          'freeHeap': 200000,
          'totalCount': 12,
          'f1': {'temp': 6.4, 'd': 0, 'ok': 1},
          'f2': {'temp': -18.4, 'd': 0, 'ok': 1},
          'room': {'temp': 20.5, 'h': 52.0},
        }),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Recuperado: -1.4 / 2.0 °C ▼'), findsOneWidget);

      // 3.c Abre modal rápido de configurar tempo base e vínculo do Freezer 1
      await tester.tap(find.byKey(const ValueKey('freezer_config_f1')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('freezer_equipment_dropdown_f1')),
        findsOneWidget,
      );
      expect(
        find.text('Auto-Reconhecimento de Retirada e Recarga'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('input_target_minutes')),
        '12',
      );
      await tester.tap(find.byKey(const ValueKey('save_door_timing_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('freezer_restart_f1')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('00:00 / 12:00'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 3.d Pressiona e segura (longPress) o Card do Freezer 1 para abrir o modal de ajuste de status
      await tester.longPress(
        find.byKey(const ValueKey('freezer_card_long_press_f1')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('freezer_status_override_dialog_f1')),
        findsOneWidget,
      );
      expect(
        find.text('Coloquei Ovos (Contar desde que fechou a porta)'),
        findsOneWidget,
      );
      expect(find.text('Freezer Vazio / Sem Ovos'), findsOneWidget);

      // Seleciona "Freezer Vazio / Sem Ovos" -> para a contagem sem sujar calibração
      await tester.tap(
        find.byKey(const ValueKey('status_override_empty_idle_f1')),
      );
      await tester.pumpAndSettle();
      expect(find.text('AGUARDANDO FORMINHAS'), findsWidgets);

      // Pressiona e segura novamente e escolhe "Coloquei Ovos (Contar desde que fechou a porta)"
      await tester.longPress(
        find.byKey(const ValueKey('freezer_card_long_press_f1')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('status_override_from_door_close_f1')),
      );
      await tester.pumpAndSettle();
      expect(find.text('CRISTALIZANDO'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 4. Abre a tela completa de Configurações e valida os dropdowns de vínculo de Sensores <-> Freezers
      await tester.tap(find.byIcon(Icons.settings_rounded), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(SettingsDialog), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings_sensor_binding_f1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings_sensor_binding_f2')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Fechar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      eggViewModel.dispose();
      freezerViewModel.dispose();
      settingsViewModel.dispose();
      freezerRepo.dispose();
      productionRepo.dispose();
      await fakeWs.dispose();
      await db.close();
    },
  );

  testWidgets(
    'Lenovo Idea Tab TB336FU (11" 2560x1600 16:10 @ DPR 2.0 -> 1280x800 dp) renders tablet-optimized 50/50 M3 Kiosk without overflow',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final fakeWs = WidgetTestFakeWs();
      final audioService = AudioService(isMuted: true);

      final fakeSupabaseCatalog = FakeSupabaseCatalogDatasource(
        remoteProducts: [
          ProductModel.fromSupabaseMap({
            'id': '11111111-1111-4111-8111-111111111111',
            'name': 'Ovo Ao Leite 250g',
            'category': 'ovos',
            'is_active': true,
          }),
        ],
        remoteEquipments: [
          EquipmentModel.fromSupabaseMap({
            'id': '24000000-0000-4000-8000-000000000001',
            'name': 'Freezer 1',
            'type': 'equipamento',
            'is_active': true,
          }),
          EquipmentModel.fromSupabaseMap({
            'id': '24000000-0000-4000-8000-000000000002',
            'name': 'Freezer 2',
            'type': 'equipamento',
            'is_active': true,
          }),
        ],
      );

      final settingsViewModel = SettingsViewModel(
        wsService: fakeWs,
        audioService: audioService,
      );
      final productionRepo = ProductionRepository(
        db.productionDao,
        fakeWs,
        remoteDatasource: fakeSupabaseCatalog,
      );
      final freezerRepo = FreezerRepository(
        freezerDao: db.freezerDao,
        wsService: fakeWs,
        productionRepo: productionRepo,
        engine: const FreezerAdaptiveEngine(),
        remoteDatasource: fakeSupabaseCatalog,
      );

      final eggViewModel = EggCountViewModel(
        productionRepo,
        audioService: audioService,
      );
      final freezerViewModel = FreezerMonitoringViewModel(
        freezerRepo,
        audioService: audioService,
      );

      // Lenovo Idea Tab TB336FU Landscape: 2560x1600 physical, DPR 2.0 -> 1280x800 dp
      tester.view.physicalSize = const Size(2560, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      late BuildContext capturedContext;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: db),
            Provider<CatalogRemoteDatasource>.value(value: fakeSupabaseCatalog),
            Provider<WebsocketService>.value(value: fakeWs),
            Provider<AudioService>.value(value: audioService),
            Provider<ProductionRepository>.value(value: productionRepo),
            Provider<FreezerRepository>.value(value: freezerRepo),
            Provider<SettingsViewModel>.value(value: settingsViewModel),
            Provider<EggCountViewModel>.value(value: eggViewModel),
            Provider<FreezerMonitoringViewModel>.value(value: freezerViewModel),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Builder(
              builder: (context) {
                capturedContext = context;
                return const DashboardView();
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(AppBreakpoints.isTabletKiosk(capturedContext), isTrue);
      expect(find.byType(EggCountCard), findsOneWidget);
      expect(find.byType(FreezerMonitoringCard), findsNWidgets(2));
      expect(tester.takeException(), isNull);

      // Inicia lote e verifica sub-tela de Ajuste com o 4º atalho de tablet (-10 Ovos)
      await tester.tap(find.text('INICIAR LOTE DE PRODUÇÃO'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ovo Ao Leite 250g'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('AJUSTAR CONTAGEM / QUEBRA'));
      await tester.pumpAndSettle();
      expect(find.text('-10 Ovos'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Voltar'));
      await tester.pumpAndSettle();

      eggViewModel.dispose();
      freezerViewModel.dispose();
      settingsViewModel.dispose();
      freezerRepo.dispose();
      productionRepo.dispose();
      await fakeWs.dispose();
      await db.close();
    },
  );

  testWidgets(
    'ProductionOrder auto-starts daily batch with plannedQty goal, displays percentage progress and celebrates when 100% goal is reached',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final fakeWs = WidgetTestFakeWs();
      final audioService = AudioService(isMuted: true);

      final product = ProductModel.fromSupabaseMap({
        'id': '11111111-1111-4111-8111-111111111111',
        'name': 'Ovo Ao Leite 250g',
        'category': 'ovos',
        'is_active': true,
      });

      final op = ProductionOrderModel(
        id: 'op-2026-001',
        recipeId: 'rec-001',
        recipeName: 'Ovo Ao Leite 250g (v1)',
        product: product,
        plannedQty: 4,
        status: 'em_processo',
        plannedStartDate: DateTime.now(),
        finishedLotCode: 'GM-20261129-0001',
      );

      final fakeSupabaseCatalog = FakeSupabaseCatalogDatasource(
        remoteProducts: [product],
        remoteEquipments: const [],
        remoteProductionOrders: [op],
      );

      final settingsViewModel = SettingsViewModel(
        wsService: fakeWs,
        audioService: audioService,
      );
      final productionRepo = ProductionRepository(
        db.productionDao,
        fakeWs,
        remoteDatasource: fakeSupabaseCatalog,
      );
      await productionRepo.ready;

      final freezerRepo = FreezerRepository(
        freezerDao: db.freezerDao,
        wsService: fakeWs,
        productionRepo: productionRepo,
        engine: const FreezerAdaptiveEngine(),
        remoteDatasource: fakeSupabaseCatalog,
      );
      await freezerRepo.ready;

      final eggViewModel = EggCountViewModel(
        productionRepo,
        audioService: audioService,
      );
      final freezerViewModel = FreezerMonitoringViewModel(
        freezerRepo,
        audioService: audioService,
      );

      tester.view.physicalSize = const Size(2560, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: db),
            Provider<CatalogRemoteDatasource>.value(value: fakeSupabaseCatalog),
            Provider<WebsocketService>.value(value: fakeWs),
            Provider<AudioService>.value(value: audioService),
            Provider<ProductionRepository>.value(value: productionRepo),
            Provider<FreezerRepository>.value(value: freezerRepo),
            Provider<SettingsViewModel>.value(value: settingsViewModel),
            Provider<EggCountViewModel>.value(value: eggViewModel),
            Provider<FreezerMonitoringViewModel>.value(value: freezerViewModel),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const DashboardView(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verifica que o lote foi aberto automaticamente pela OP com meta do dia de 4 ovos (sem campanha vinculada -> barra de campanha não é exibida)
      expect(eggViewModel.hasActiveBatch.value, isTrue);
      expect(eggViewModel.dailyTargetEggs.value, 4);
      expect(eggViewModel.hasProductTotalTarget.value, isFalse);
      expect(
        find.byKey(const ValueKey('daily_goal_progress_bar_section')),
        findsNothing,
      );

      // Envia 2 ovos (50% da meta do dia -> ainda não celebra)
      fakeWs.rawDataController.add(
        HitRawData(type: TypeRawDataEnum.hit, totalCount: 1),
      );
      await tester.pump();
      fakeWs.rawDataController.add(
        HitRawData(type: TypeRawDataEnum.hit, totalCount: 2),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(eggViewModel.dailyTargetPercent.value, 50);
      expect(eggViewModel.isCelebratingGoal.value, isFalse);

      // Envia o 3º e o 4º ovo (100% da meta -> dispara celebração!)
      fakeWs.rawDataController.add(
        HitRawData(type: TypeRawDataEnum.hit, totalCount: 3),
      );
      await tester.pump();
      fakeWs.rawDataController.add(
        HitRawData(type: TypeRawDataEnum.hit, totalCount: 4),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(eggViewModel.dailyTargetPercent.value, 100);
      expect(eggViewModel.isDailyTargetReached.value, isTrue);
      expect(eggViewModel.isCelebratingGoal.value, isTrue);
      expect(find.text('PARABÉNS, EQUIPE!'), findsOneWidget);
      expect(find.text('100% DA META CONCLUÍDA!'), findsOneWidget);
      expect(find.text('🏆 META BATIDA'), findsOneWidget);

      // Toca em "CONTINUAR PRODUÇÃO" para fechar o modal festivo e continuar trabalhando
      await tester.tap(find.byKey(const ValueKey('dismiss_goal_celebration_btn')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(eggViewModel.isCelebratingGoal.value, isFalse);
      expect(find.text('PARABÉNS, EQUIPE!'), findsNothing);
      // Selo dourado permanece no card
      expect(find.text('🏆 META BATIDA'), findsOneWidget);

      // Aguarda debounce de 2s do sync de progresso da OP
      await tester.pump(const Duration(seconds: 3));
      expect(fakeSupabaseCatalog.updatedOrderProgress['op-2026-001']?.actualQty, 4);

      eggViewModel.dispose();
      freezerViewModel.dispose();
      settingsViewModel.dispose();
      freezerRepo.dispose();
      productionRepo.dispose();
      await fakeWs.dispose();
      await db.close();
    },
  );

  testWidgets(
    'OP auto-applies previous day box remainder (732 -> 0/18) and lets operator adjust remaining first-box eggs or reset to normal (50) without overflow',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final fakeWs = WidgetTestFakeWs();
      final audioService = AudioService(isMuted: true);

      final product = ProductModel.fromSupabaseMap({
        'id': '11111111-1111-4111-8111-111111111111',
        'name': 'Ovo Ao Leite 250g',
        'category': 'ovos',
        'is_active': true,
      });

      // Fallback de OP anterior concluída ontem com 732 ovos (sobra 32 -> faltam 18 na 1ª caixa)
      final yesterdayOp = ProductionOrderModel(
        id: 'op-yesterday-732',
        recipeId: 'rec-001',
        recipeName: 'Ovo Ao Leite 250g (v1)',
        product: product,
        plannedQty: 800,
        actualQty: 732,
        status: 'concluido',
      );

      final todayOp = ProductionOrderModel(
        id: 'op-today-continue',
        recipeId: 'rec-001',
        recipeName: 'Ovo Ao Leite 250g (v1)',
        product: product,
        plannedQty: 750,
        status: 'em_processo',
        plannedStartDate: DateTime.now(),
      );

      final fakeSupabaseCatalog = FakeSupabaseCatalogDatasource(
        remoteProducts: [product],
        remoteEquipments: const [],
        remoteProductionOrders: [todayOp],
        historicalProductionOrders: [yesterdayOp],
      );

      final settingsViewModel = SettingsViewModel(
        wsService: fakeWs,
        audioService: audioService,
      );
      final productionRepo = ProductionRepository(
        db.productionDao,
        fakeWs,
        remoteDatasource: fakeSupabaseCatalog,
      );
      await productionRepo.ready;

      final freezerRepo = FreezerRepository(
        freezerDao: db.freezerDao,
        wsService: fakeWs,
        productionRepo: productionRepo,
        engine: const FreezerAdaptiveEngine(),
        remoteDatasource: fakeSupabaseCatalog,
      );
      await freezerRepo.ready;

      final eggViewModel = EggCountViewModel(
        productionRepo,
        audioService: audioService,
      );
      final freezerViewModel = FreezerMonitoringViewModel(
        freezerRepo,
        audioService: audioService,
      );

      // Testa na menor resolução Kiosk suportada (Samsung Galaxy A05 Landscape 1600x720 @ DPR 1.9)
      tester.view.physicalSize = const Size(1600, 720);
      tester.view.devicePixelRatio = 1.9;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: db),
            Provider<CatalogRemoteDatasource>.value(value: fakeSupabaseCatalog),
            Provider<WebsocketService>.value(value: fakeWs),
            Provider<AudioService>.value(value: audioService),
            Provider<ProductionRepository>.value(value: productionRepo),
            Provider<FreezerRepository>.value(value: freezerRepo),
            Provider<SettingsViewModel>.value(value: settingsViewModel),
            Provider<EggCountViewModel>.value(value: eggViewModel),
            Provider<FreezerMonitoringViewModel>.value(value: freezerViewModel),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const DashboardView(),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 1. Por padrão iniciou automaticamente com 0 / 18 (+32 da caixa anterior)
      expect(eggViewModel.carryOverUnits.value, 32);
      expect(eggViewModel.currentBoxTargetCapacity.value, 18);
      expect(find.text('/ 18'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('carry_over_first_box_strip')),
        findsOneWidget,
      );

      // 2. Passa 1 ovo na esteira -> continua mostrando a faixa da 1ª caixa junto com o badge de confirmação, sem overflow!
      fakeWs.rawDataController.add(
        HitRawData(type: TypeRawDataEnum.hit, totalCount: 1),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(eggViewModel.currentBoxCount.value, 1);
      expect(
        find.byKey(const ValueKey('carry_over_first_box_strip')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('egg_last_hit_confirmation_badge')),
        findsOneWidget,
      );

      // 3. Clica em "Ajustar" no card principal e muda "Faltam na 1ª caixa" de 18 para 15 (= 35 na caixa)
      await tester.tap(find.byKey(const ValueKey('card_adjust_first_box_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('first_box_adjust_dialog')),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const ValueKey('first_box_target_input')),
        '15',
      );
      await tester.pump();
      expect(find.textContaining('= 35 un. já na caixa'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('first_box_confirm_btn')));
      await tester.pumpAndSettle();
      expect(eggViewModel.carryOverUnits.value, 35);
      expect(eggViewModel.currentBoxTargetCapacity.value, 15);
      expect(find.text('/ 15'), findsOneWidget);

      // 4. Clica em "Normal (50)" direto no card -> volta imediatamente para 1 / 50
      await tester.tap(find.byKey(const ValueKey('card_reset_first_box_btn')));
      await tester.pumpAndSettle();
      expect(eggViewModel.carryOverUnits.value, 0);
      expect(eggViewModel.currentBoxTargetCapacity.value, 50);
      expect(find.text('/ 50'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('carry_over_first_box_strip')),
        findsNothing,
      );

      eggViewModel.dispose();
      freezerViewModel.dispose();
      settingsViewModel.dispose();
      freezerRepo.dispose();
      productionRepo.dispose();
      await fakeWs.dispose();
      await db.close();
    },
  );

  testWidgets(
    'Campaign target displays remaining total & progress on main card, celebrates daily OP goal separately, shows progress in product list and opens Master-Detail view',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final fakeWs = WidgetTestFakeWs();
      final audioService = AudioService(isMuted: true);

      final prodOvoLeite = ProductModel.fromSupabaseMap({
        'id': '11111111-1111-4111-8111-111111111111',
        'name': 'Ovo Ao Leite 250g',
        'category': 'ovos',
        'default_box_capacity': 50,
        'is_active': true,
      });

      final prodOvoBranco = ProductModel.fromSupabaseMap({
        'id': '33333333-3333-4333-8333-333333333333',
        'name': 'Ovo Branco 250g',
        'category': 'ovos',
        'default_box_capacity': 50,
        'is_active': true,
      });

      final todayOp = ProductionOrderModel(
        id: 'op-camp-today-1',
        recipeId: 'rec-ovo-leite',
        recipeName: 'Ovo Ao Leite 250g (v1)',
        product: prodOvoLeite,
        plannedQty: 3, // Meta do dia = 3 ovos (para testar o Parabéns da meta do dia)
        status: 'em_processo',
        plannedStartDate: DateTime.now(),
        finishedLotCode: 'GM-PASCOA-01',
        campaignPlanId: 'plan-pascoa-2027',
      );

      final campaignRowLeite = KioskProductionTargetModel.fromSupabaseMap({
        'recipe_id': 'rec-ovo-leite',
        'recipe_version': 1,
        'is_default_recipe': true,
        'product_id': prodOvoLeite.id,
        'product_name': prodOvoLeite.name,
        'label_name': prodOvoLeite.name,
        'unit_label': 'ovos',
        'unit_weight_grams': 250,
        'default_box_capacity': 50,
        'target_source': 'campaign',
        'has_target': true,
        'has_campaign_target': true,
        'has_open_today_order': true,
        'campaign_plan_id': 'plan-pascoa-2027',
        'campaign_name': 'Páscoa 2027',
        'is_used_in_other_products': true,
        'target_qty': 200,
        'direct_qty': 150,
        'dependency_qty': 50,
        'completed_qty': 100, // 100 já concluídos em dias anteriores
        'remaining_qty': 100, // Faltam 100 na campanha!
        'progress_pct': 50,
        'remaining_boxes_ceil': 2,
        'remaining_full_boxes': 2,
        'remaining_loose_units': 0,
        'today_planned_qty': 3,
        'today_completed_qty': 0,
        'origins': [
          {
            'label': 'Demanda direta (Lojas Próprias)',
            'quantity': 150,
            'unit_label': 'ovos',
            'is_sub_recipe_dependency': false,
          },
          {
            'label': 'Para Cesta Ouro (50 un)',
            'quantity': 50,
            'unit_label': 'ovos',
            'is_sub_recipe_dependency': true,
            'parent_recipe_name': 'Cesta Ouro',
          },
        ],
        'completed_orders': [
          {
            'id': 'op-old-1',
            'finished_lot_code': 'GM-ANT-001',
            'actual_qty': 100,
            'scrap_qty': 2,
            'completed_at': '2026-11-30T18:00:00Z',
          },
        ],
        'today_orders': [
          {
            'id': 'op-camp-today-1',
            'status': 'em_processo',
            'planned_qty': 3,
            'actual_qty': 0,
            'scrap_qty': 0,
            'finished_lot_code': 'GM-PASCOA-01',
            'campaign_plan_id': 'plan-pascoa-2027',
          },
        ],
      });

      final campaignRowBranco = KioskProductionTargetModel.fromSupabaseMap({
        'recipe_id': 'rec-ovo-branco',
        'recipe_version': 1,
        'is_default_recipe': true,
        'product_id': prodOvoBranco.id,
        'product_name': prodOvoBranco.name,
        'label_name': prodOvoBranco.name,
        'unit_label': 'ovos',
        'unit_weight_grams': 250,
        'default_box_capacity': 50,
        'target_source': 'campaign',
        'has_target': true,
        'has_campaign_target': true,
        'has_open_today_order': false,
        'campaign_plan_id': 'plan-pascoa-2027',
        'campaign_name': 'Páscoa 2027',
        'is_used_in_other_products': false,
        'target_qty': 80,
        'direct_qty': 80,
        'dependency_qty': 0,
        'completed_qty': 20,
        'remaining_qty': 60,
        'progress_pct': 25,
        'remaining_boxes_ceil': 2,
        'remaining_full_boxes': 1,
        'remaining_loose_units': 10,
        'today_planned_qty': 0,
        'today_completed_qty': 0,
        'origins': [
          {
            'label': 'Demanda direta',
            'quantity': 80,
            'unit_label': 'ovos',
            'is_sub_recipe_dependency': false,
          },
        ],
        'completed_orders': const [],
        'today_orders': const [],
      });

      final fakeSupabaseCatalog = FakeSupabaseCatalogDatasource(
        remoteProducts: [prodOvoLeite, prodOvoBranco],
        remoteEquipments: const [],
        remoteProductionOrders: [todayOp],
        remoteCampaignTargets: [campaignRowLeite, campaignRowBranco],
      );

      final settingsViewModel = SettingsViewModel(
        wsService: fakeWs,
        audioService: audioService,
      );
      final productionRepo = ProductionRepository(
        db.productionDao,
        fakeWs,
        remoteDatasource: fakeSupabaseCatalog,
      );
      await productionRepo.ready;

      final freezerRepo = FreezerRepository(
        freezerDao: db.freezerDao,
        wsService: fakeWs,
        productionRepo: productionRepo,
        engine: const FreezerAdaptiveEngine(),
        remoteDatasource: fakeSupabaseCatalog,
      );
      await freezerRepo.ready;

      final eggViewModel = EggCountViewModel(
        productionRepo,
        audioService: audioService,
      );
      final freezerViewModel = FreezerMonitoringViewModel(
        freezerRepo,
        audioService: audioService,
      );

      tester.view.physicalSize = const Size(2560, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppDatabase>.value(value: db),
            Provider<CatalogRemoteDatasource>.value(value: fakeSupabaseCatalog),
            Provider<WebsocketService>.value(value: fakeWs),
            Provider<AudioService>.value(value: audioService),
            Provider<ProductionRepository>.value(value: productionRepo),
            Provider<FreezerRepository>.value(value: freezerRepo),
            Provider<SettingsViewModel>.value(value: settingsViewModel),
            Provider<EggCountViewModel>.value(value: eggViewModel),
            Provider<FreezerMonitoringViewModel>.value(value: freezerViewModel),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const DashboardView(),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 1. Card principal mostra o Total Faltando da Campanha vinculada à OP (100) e Feito / Total (100 / 200 ovos) em vez da meta do dia (3)
      expect(
        fakeSupabaseCatalog.lastRequestedCampaignPlanId,
        'plan-pascoa-2027',
      );
      expect(find.text('TOTAL'), findsOneWidget);
      expect(find.text('CAIXAS FECHADAS'), findsOneWidget);
      expect(find.text('FALTA 100 • 50%'), findsOneWidget);
      expect(find.text('100 / 200 ovos'), findsOneWidget);

      // 2. Passam 3 ovos na esteira: abate em tempo real (Falta 97, Feito 103 / 200) E dispara o Parabéns da Meta do Dia (3)!
      fakeWs.rawDataController.add(
        HitRawData(type: TypeRawDataEnum.hit, totalCount: 1),
      );
      await tester.pump();
      fakeWs.rawDataController.add(
        HitRawData(type: TypeRawDataEnum.hit, totalCount: 2),
      );
      await tester.pump();
      fakeWs.rawDataController.add(
        HitRawData(type: TypeRawDataEnum.hit, totalCount: 3),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('FALTA 97 • 52%'), findsOneWidget);
      expect(find.text('103 / 200 ovos'), findsOneWidget);
      expect(eggViewModel.isCelebratingGoal.value, isTrue);
      expect(find.text('PARABÉNS, EQUIPE!'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('dismiss_goal_celebration_btn')));
      await tester.pump(const Duration(milliseconds: 400));

      // 3. Toca na barra de progresso da campanha -> abre a Tela de Detalhamento Master-Detail
      await tester.tap(
        find.byKey(const ValueKey('daily_goal_progress_bar_section')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('product_production_detail_view')),
        findsOneWidget,
      );
      expect(find.text('FALTA NA CAMPANHA'), findsOneWidget);
      expect(find.text('Para Cesta Ouro (50 un)'), findsOneWidget);

      // Troca para a aba 'OPs de Hoje & Lotes' no painel direito
      await tester.tap(find.textContaining('OPs de Hoje & Lotes'));
      await tester.pumpAndSettle();
      expect(find.text('Lote GM-ANT-001'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Volta para o Dashboard
      await tester.tap(find.text('Voltar'));
      await tester.pumpAndSettle();

      // 4. Abre a listagem de produtos ('TROCAR / LOTE'): OVOS selecionado por padrão, chip CAMPANHA presente, cards mostram Feito / Falta
      await tester.tap(find.byKey(const ValueKey('manage_active_batch_btn')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('filter_chip_ovos')), findsOneWidget);
      expect(find.byKey(const ValueKey('filter_chip_campanha')), findsOneWidget);
      expect(find.text('Falta: 97 (2 cx)'), findsOneWidget);
      expect(find.text('Feito: 103 / 200'), findsOneWidget);
      expect(find.text('Falta: 60 (2 cx)'), findsOneWidget);
      expect(find.text('Feito: 20 / 80'), findsOneWidget);

      // 5. Abre os Detalhes do Ovo Branco direto pelo botão 'Detalhes' do card na listagem
      await tester.tap(
        find.byKey(ValueKey('product_detail_btn_${prodOvoBranco.id}')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('1 cx fechadas + 10 ovos'), findsOneWidget);

      await tester.tap(find.text('Voltar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Voltar'));
      await tester.pumpAndSettle();

      await tester.pump(const Duration(seconds: 3));

      eggViewModel.dispose();
      freezerViewModel.dispose();
      settingsViewModel.dispose();
      freezerRepo.dispose();
      productionRepo.dispose();
      await fakeWs.dispose();
      await db.close();
    },
  );
}
