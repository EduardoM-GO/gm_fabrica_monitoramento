import 'dart:async';
import 'dart:math';

import 'package:gm_fabrica_monitoramento/src/core/exceptions/base_exception.dart';
import 'package:gm_fabrica_monitoramento/src/data/local/daos/production_dao.dart';
import 'package:gm_fabrica_monitoramento/src/data/local/enum/adjustment_reason_enum.dart';
import 'package:gm_fabrica_monitoramento/src/data/remote/supabase_catalog_datasource.dart';
import 'package:gm_fabrica_monitoramento/src/data/websocket/raw_data/hit_raw_data.dart';
import 'package:gm_fabrica_monitoramento/src/data/websocket/raw_data/room_raw_data.dart';
import 'package:gm_fabrica_monitoramento/src/data/websocket/raw_data/telemetry_raw_data.dart';
import 'package:gm_fabrica_monitoramento/src/data/websocket/websocket_service.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/daily_production_accounting_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/kiosk_production_target_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/product_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/production_batch_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/production_order_model.dart';
import 'package:gm_fabrica_monitoramento/src/utils/result.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class ProductionRepository {
  final ProductionDao _dao;
  final WebsocketService _wsService;
  final CatalogRemoteDatasource? remoteDatasource;

  StreamSubscription? _wsSubscription;
  Timer? _midnightTimer;
  Timer? _bufferFlushTimer;
  Timer? _orderProgressSyncTimer;
  late final Future<void> _readyFuture;

  ProductionBatchModel? _activeBatch;
  ProductionOrderModel? _activeProductionOrder;
  int _activeTargetEggs = 0;
  List<ProductionOrderModel> _availableProductionOrders = const [];
  Map<String, KioskProductionTargetModel> _rawTargetsByProductId = const {};
  Map<String, KioskProductionTargetModel> _liveTargetsByProductId = const {};
  bool _manualClosedToday = false;
  DailyProductionAccountingModel _currentAccounting =
      DailyProductionAccountingModel.zero(DateTime.now());
  List<ProductModel> _availableProducts = const [];
  bool _isSyncingProducts = false;
  String? _lastProductsSyncError;
  RoomRawData? _currentRoom;
  double? _lastLoggedRoomTemp;
  double? _lastLoggedRoomHumidity;
  DateTime? _lastLoggedRoomAt;
  int? _lastHardwareCount;
  int? _lastBootId;
  int _uncountedDiscardOffset = 0;
  int _activeBatchNetCount = 0;
  int _activeBatchUncountedDiscardOffset = 0;
  int _closedBatchesCompletedBoxesToday = 0;
  final Map<String, int> _closedBatchesNetTodayByProduct = {};
  final Map<String, int> _closedBatchesBoxesTodayByProduct = {};
  bool _isDisposed = false;

  /// Mapa de sobra da caixa anterior (`carryOverUnits`) vinculada a cada `batchId` iniciado hoje.
  /// Permite que a 1ª caixa de um lote feche com apenas `(boxCap - carryOverUnits)` ovos sem inflar o Total do Dia.
  final Map<String, int> _carryOverByBatchId = {};

  final _carryOverUnitsController = StreamController<int>.broadcast();
  final _activeBatchNetCountController = StreamController<int>.broadcast();
  final _activeOrderController =
      StreamController<ProductionOrderModel?>.broadcast();
  final _targetEggsController = StreamController<int>.broadcast();
  final _availableOrdersController =
      StreamController<List<ProductionOrderModel>>.broadcast();
  final _productionTargetsController =
      StreamController<Map<String, KioskProductionTargetModel>>.broadcast();

  // Streams reativos para a UI (latência zero - Hot Path)
  final _activeBatchController =
      StreamController<ProductionBatchModel?>.broadcast();
  final _hitEventController =
      StreamController<
        ({int rawHardwareCount, int delta, bool isDirectHit})
      >.broadcast();
  final _conveyorWithoutBatchController =
      StreamController<bool>.broadcast();
  final _dailyAccountingController =
      StreamController<DailyProductionAccountingModel>.broadcast();
  final _productsController =
      StreamController<List<ProductModel>>.broadcast();
  final _productsLoadingController = StreamController<bool>.broadcast();
  final _productsErrorController = StreamController<String?>.broadcast();
  final _roomController = StreamController<RoomRawData?>.broadcast();

  // Buffer em segundo plano para persistência no Drift SQLite (Warm Path)
  final List<({String batchId, int hardwareCount, DateTime timestamp})>
  _hitBuffer = [];

  ProductionRepository(
    this._dao,
    this._wsService, {
    this.remoteDatasource,
  }) {
    _startHardwareListener();
    _readyFuture = _init();
  }

  /// Aguarda a restauração do estado local (lote ativo do dia, produtos em cache e contabilidade)
  Future<void> get ready => _readyFuture;

  Stream<ProductionBatchModel?> get activeBatchStream =>
      _activeBatchController.stream;
  Stream<({int rawHardwareCount, int delta, bool isDirectHit})>
  get hitEventStream => _hitEventController.stream;
  Stream<bool> get conveyorWithoutBatchStream =>
      _conveyorWithoutBatchController.stream;
  Stream<DailyProductionAccountingModel> get dailyAccountingStream =>
      _dailyAccountingController.stream;
  Stream<List<ProductModel>> get availableProductsStream =>
      _productsController.stream;
  Stream<bool> get isSyncingProductsStream =>
      _productsLoadingController.stream;
  Stream<String?> get productsSyncErrorStream =>
      _productsErrorController.stream;
  Stream<RoomRawData?> get roomStream => _roomController.stream;
  Stream<int> get activeCarryOverUnitsStream =>
      _carryOverUnitsController.stream;
  Stream<int> get activeBatchNetCountStream =>
      _activeBatchNetCountController.stream;
  Stream<ProductionOrderModel?> get activeProductionOrderStream =>
      _activeOrderController.stream;
  Stream<int> get activeTargetEggsStream => _targetEggsController.stream;
  Stream<List<ProductionOrderModel>> get availableProductionOrdersStream =>
      _availableOrdersController.stream;
  Stream<Map<String, KioskProductionTargetModel>>
  get productionTargetsByProductStream => _productionTargetsController.stream;

  ProductionBatchModel? get currentActiveBatch => _activeBatch;
  ProductionOrderModel? get currentActiveProductionOrder =>
      _activeProductionOrder;
  int get currentActiveTargetEggs => _activeTargetEggs;
  List<ProductionOrderModel> get currentAvailableProductionOrders =>
      _availableProductionOrders;
  Map<String, KioskProductionTargetModel> get currentProductionTargetsByProduct =>
      _liveTargetsByProductId;
  int get currentActiveCarryOverUnits => _activeBatch != null
      ? (_carryOverByBatchId[_activeBatch!.id] ?? _activeBatch!.carryOverUnits)
      : 0;
  int get currentActiveBatchNetCount => _activeBatchNetCount;
  DailyProductionAccountingModel get currentDailyAccounting =>
      _currentAccounting;
  List<ProductModel> get currentProducts => _availableProducts;
  bool get isSyncingProducts => _isSyncingProducts;
  String? get lastProductsSyncError => _lastProductsSyncError;
  RoomRawData? get currentRoom => _currentRoom;

  Future<void> _init() async {
    if (_isDisposed) return;
    // 1. Carrega produtos já sincronizados no SQLite local (zero mocks)
    final localProductsResult = await _dao.getActiveProducts();
    if (_isDisposed) return;
    if (localProductsResult.isOk) {
      _availableProducts = localProductsResult.valueOrThrow;
      if (!_productsController.isClosed) {
        _productsController.add(_availableProducts);
      }
    }

    // 2. Verifica e encerra qualquer lote deixado aberto em dias anteriores
    await checkAndCloseExpiredBatches();
    if (_isDisposed) return;
    await _restoreManualClosedFlag();
    if (_isDisposed) return;

    // 3. Carrega lote ativo atual (se houver para o dia de hoje)
    final activeResult = await _dao.getActiveBatch();
    if (_isDisposed) return;
    if (activeResult.isOk) {
      final restored = activeResult.valueOrThrow;
      if (restored != null) {
        if (restored.carryOverUnits > 0) {
          _carryOverByBatchId[restored.id] = restored.carryOverUnits;
        } else {
          await _restoreCarryOverForBatch(restored.id);
          final legacyCarry = _carryOverByBatchId[restored.id] ?? 0;
          if (legacyCarry > 0) {
            await _dao.updateBatchCarryOver(
              batchId: restored.id,
              carryOverUnits: legacyCarry,
            );
          }
        }
        await _restoreOrderMetadataForBatch(restored.id);
        final resolvedCarry =
            _carryOverByBatchId[restored.id] ?? restored.carryOverUnits;
        // Caso já tenha chegado algum frame de telemetria do ESP32 durante o _init(),
        // reconcilia a diferença entre o hardware e a última quantidade persistida
        if (_lastHardwareCount != null &&
            _lastHardwareCount! > restored.actualQuantity) {
          _activeBatch = restored.copyWith(
            actualQuantity: _lastHardwareCount!,
            carryOverUnits: resolvedCarry,
          );
          await _dao.updateBatchProgress(
            batchId: restored.id,
            actualHardwareCount: _lastHardwareCount!,
          );
        } else {
          _activeBatch = restored.copyWith(carryOverUnits: resolvedCarry);
          _lastHardwareCount ??= _activeBatch!.actualQuantity;
        }
        final adjSummary =
            (await _dao.getBatchAdjustmentsSummary(restored.id)).valueOrNull;
        final netDelta = adjSummary?.netDelta ?? 0;
        _activeBatchNetCount =
            (_activeBatch!.producedQuantity +
                    netDelta +
                    _activeBatchUncountedDiscardOffset)
                .clamp(0, 99999999);
        if (!_conveyorWithoutBatchController.isClosed) {
          _conveyorWithoutBatchController.add(false);
        }
      } else {
        _activeBatch = null;
        _activeProductionOrder = null;
        _activeTargetEggs = 0;
        _activeBatchNetCount = 0;
        _activeBatchUncountedDiscardOffset = 0;
      }
      if (!_activeBatchController.isClosed) {
        _activeBatchController.add(_activeBatch);
      }
      if (!_carryOverUnitsController.isClosed) {
        _carryOverUnitsController.add(currentActiveCarryOverUnits);
      }
      if (!_activeBatchNetCountController.isClosed) {
        _activeBatchNetCountController.add(_activeBatchNetCount);
      }
      if (!_activeOrderController.isClosed) {
        _activeOrderController.add(_activeProductionOrder);
      }
      if (!_targetEggsController.isClosed) {
        _targetEggsController.add(_activeTargetEggs);
      }
    }

    // 4. Emite a contabilidade inicial do dia
    if (_isDisposed) return;
    await refreshDailyAccounting();
    if (_isDisposed) return;

    // 5. Agenda timer para a virada da meia-noite (00:00:00)
    _scheduleMidnightTimer();

    // 6. Busca produtos, Ordens de Produção e Metas de Campanha do Supabase em background
    unawaited(refreshProductsFromSupabase());
    unawaited(refreshProductionOrdersFromSupabase());
    unawaited(refreshProductionTargetsFromSupabase());
  }

  /// Sincroniza e garante que o lote ativo do dia continue aberto ao voltar para o app (onResume),
  /// ou seja fechado automaticamente caso tenha virado o dia (00:00).
  Future<void> onAppLifecycleStateChanged({required bool isResumed}) async {
    if (!isResumed) {
      await _flushBuffer();
      return;
    }

    await checkAndCloseExpiredBatches();
    await _restoreManualClosedFlag();
    final activeResult = await _dao.getActiveBatch();
    if (activeResult.isOk) {
      final restored = activeResult.valueOrThrow;
      if (restored != null) {
        final mergedActual = max(
          restored.actualQuantity,
          _activeBatch?.id == restored.id
              ? _activeBatch!.actualQuantity
              : restored.actualQuantity,
        );
        _activeBatch = restored.copyWith(actualQuantity: mergedActual);
        _lastHardwareCount ??= _activeBatch!.actualQuantity;
      } else {
        _activeBatch = null;
        _activeProductionOrder = null;
        _activeTargetEggs = 0;
        _activeBatchNetCount = 0;
        _activeBatchUncountedDiscardOffset = 0;
      }
      if (!_activeBatchController.isClosed) {
        _activeBatchController.add(_activeBatch);
      }
      if (!_carryOverUnitsController.isClosed) {
        _carryOverUnitsController.add(currentActiveCarryOverUnits);
      }
      if (!_activeBatchNetCountController.isClosed) {
        _activeBatchNetCountController.add(_activeBatchNetCount);
      }
      if (!_activeOrderController.isClosed) {
        _activeOrderController.add(_activeProductionOrder);
      }
      if (!_targetEggsController.isClosed) {
        _targetEggsController.add(_activeTargetEggs);
      }
    }
    await refreshDailyAccounting();
    unawaited(refreshProductionOrdersFromSupabase());
    unawaited(refreshProductionTargetsFromSupabase());
  }

  String? _resolveLinkedCampaignPlanId({String? forProductId}) {
    final activeOrderPlan = _activeProductionOrder?.campaignPlanId?.trim();
    if (activeOrderPlan != null && activeOrderPlan.isNotEmpty) {
      if (forProductId == null ||
          _activeProductionOrder?.product.id == forProductId) {
        return activeOrderPlan;
      }
    }

    if (forProductId != null && forProductId.isNotEmpty) {
      for (final o in _availableProductionOrders) {
        if (o.product.id == forProductId) {
          final p = o.campaignPlanId?.trim();
          if (p != null && p.isNotEmpty) return p;
        }
      }
    }

    if (activeOrderPlan != null && activeOrderPlan.isNotEmpty) {
      return activeOrderPlan;
    }

    for (final o in _availableProductionOrders) {
      final p = o.campaignPlanId?.trim();
      if (p != null && p.isNotEmpty) return p;
    }

    return null;
  }

  /// Sincroniza as metas consolidadas da Campanha vinculada à operação (`campaign_plan_id`)
  /// ou em produção (`v_kiosk_campaign_production`) no Supabase, reconciliando em 0ms.
  Future<Result<Map<String, KioskProductionTargetModel>>>
  refreshProductionTargetsFromSupabase({String? linkedCampaignPlanId}) =>
      Result.catchInAsync(
        fn: () async {
          final remote = remoteDatasource;
          if (remote == null) {
            _recomputeAndEmitLiveTargets();
            return _liveTargetsByProductId;
          }

          final resolvedPlanId =
              (linkedCampaignPlanId != null &&
                  linkedCampaignPlanId.trim().isNotEmpty)
              ? linkedCampaignPlanId.trim()
              : _resolveLinkedCampaignPlanId();

          final rows = await remote.fetchKioskProductionTargets(
            linkedCampaignPlanId: resolvedPlanId,
          );
          final nextRaw = <String, KioskProductionTargetModel>{};
          final activeOrderRecipeId = _activeProductionOrder?.recipeId;

          for (final row in rows) {
            if (row.productId.isEmpty || !row.hasCampaignTarget) continue;
            final existing = nextRaw[row.productId];
            if (existing == null) {
              nextRaw[row.productId] = row;
              continue;
            }
            // Caso um mesmo produto possua mais de uma receita na campanha, prioriza a receita da OP ativa ou a receita padrão
            final rowMatchesActive =
                activeOrderRecipeId != null &&
                row.recipeId == activeOrderRecipeId;
            final existingMatchesActive =
                activeOrderRecipeId != null &&
                existing.recipeId == activeOrderRecipeId;
            if (rowMatchesActive && !existingMatchesActive) {
              nextRaw[row.productId] = row;
            } else if (!existingMatchesActive &&
                row.isDefaultRecipe &&
                !existing.isDefaultRecipe) {
              nextRaw[row.productId] = row;
            }
          }

          _rawTargetsByProductId = nextRaw;
          _recomputeAndEmitLiveTargets();
          _syncDailyTargetFromCampaignRowIfNeeded();
          return _liveTargetsByProductId;
        },
        tag: 'ProductionRepository.refreshProductionTargetsFromSupabase',
      );

  /// Busca sob demanda o detalhamento completo da campanha para um produto específico,
  /// priorizando a campanha vinculada à operação (`campaign_plan_id`).
  Future<Result<KioskProductionTargetModel?>> fetchProductTargetDetail({
    required String productId,
    String? recipeId,
  }) => Result.catchInAsync(
    fn: () async {
      final remote = remoteDatasource;
      if (remote != null) {
        final linkedPlanId = _resolveLinkedCampaignPlanId(
          forProductId: productId,
        );
        final fetched = await remote.fetchProductProductionTarget(
          productId: productId,
          recipeId: recipeId,
          linkedCampaignPlanId: linkedPlanId,
        );
        if (fetched != null &&
            fetched.productId.isNotEmpty &&
            fetched.hasCampaignTarget) {
          _rawTargetsByProductId = {
            ..._rawTargetsByProductId,
            productId: fetched,
          };
          _recomputeAndEmitLiveTargets();
          return _liveTargetsByProductId[productId];
        }
      }
      return _liveTargetsByProductId[productId];
    },
    tag: 'ProductionRepository.fetchProductTargetDetail',
  );

  void _syncDailyTargetFromCampaignRowIfNeeded() {
    final activeProdId = _activeBatch?.product.id;
    if (activeProdId == null) return;
    final rawRow = _rawTargetsByProductId[activeProdId];
    if (rawRow == null) return;

    // Quando há OPs programadas no dia na campanha (`today_planned_qty`), sincroniza como Meta do Dia para o Parabéns
    if (rawRow.todayPlannedQty > 0 && _activeTargetEggs != rawRow.todayPlannedQty) {
      _activeTargetEggs = rawRow.todayPlannedQty;
      if (!_targetEggsController.isClosed) {
        _targetEggsController.add(_activeTargetEggs);
      }
    }
  }

  void _recomputeAndEmitLiveTargets({String? onlyProductId}) {
    if (_isDisposed) return;

    if (onlyProductId != null && _liveTargetsByProductId.isNotEmpty) {
      final raw = _rawTargetsByProductId[onlyProductId];
      if (raw != null && raw.hasCampaignTarget) {
        final localNet = _currentAccounting.netForProduct(onlyProductId);
        _liveTargetsByProductId = {
          ..._liveTargetsByProductId,
          onlyProductId: raw.withLiveTodayProduction(localNet),
        };
        if (!_productionTargetsController.isClosed) {
          _productionTargetsController.add(_liveTargetsByProductId);
        }
      }
      return;
    }

    final nextLive = <String, KioskProductionTargetModel>{};
    for (final entry in _rawTargetsByProductId.entries) {
      if (!entry.value.hasCampaignTarget) continue;
      final localNet = _currentAccounting.netForProduct(entry.key);
      nextLive[entry.key] = entry.value.withLiveTodayProduction(localNet);
    }

    _liveTargetsByProductId = nextLive;
    if (!_productionTargetsController.isClosed) {
      _productionTargetsController.add(_liveTargetsByProductId);
    }
  }

  /// Busca as Ordens de Produção (`public.production_orders`) planejadas ou em processo no Supabase.
  /// Se não houver lote aberto hoje (e o operador não tiver encerrado manualmente o turno de hoje),
  /// abre automaticamente a produção do dia com o produto e a quantidade planejada (`plannedQty`) como meta.
  Future<Result<List<ProductionOrderModel>>>
  refreshProductionOrdersFromSupabase({
    bool autoStartIfIdle = true,
  }) => Result.catchInAsync(
    fn: () async {
      final remote = remoteDatasource;
      if (remote == null) {
        return _availableProductionOrders;
      }

      final orders = await remote.fetchActiveProductionOrders();
      _availableProductionOrders = orders;
      if (!_availableOrdersController.isClosed) {
        _availableOrdersController.add(_availableProductionOrders);
      }
      // Recarrega a campanha vinculada assim que as OPs (com `campaign_plan_id`) chegam do Supabase
      unawaited(refreshProductionTargetsFromSupabase());

      // Se já existe um lote ativo vinculado a uma OP, atualiza a meta caso o gestor tenha editado a OP
      if (_activeBatch != null) {
        if (_activeProductionOrder != null) {
          final updatedOrder = orders
              .where((o) => o.id == _activeProductionOrder!.id)
              .firstOrNull;
          if (updatedOrder != null) {
            _activeProductionOrder = updatedOrder;
            _activeTargetEggs = updatedOrder.plannedQty;
            await _persistOrderMetadataForBatch(
              batchId: _activeBatch!.id,
              orderId: updatedOrder.id,
              targetEggs: updatedOrder.plannedQty,
            );
            if (!_activeOrderController.isClosed) {
              _activeOrderController.add(_activeProductionOrder);
            }
            if (!_targetEggsController.isClosed) {
              _targetEggsController.add(_activeTargetEggs);
            }
          }
        } else {
          // Se o lote ativo foi aberto sem OP (ou antes de carregar as OPs),
          // mas há uma OP do mesmo produto para hoje, vincula a meta automaticamente!
          final now = DateTime.now();
          final matchingOrder = orders
              .where(
                (o) =>
                    o.product.id == _activeBatch!.product.id &&
                    o.isScheduledForDate(now),
              )
              .firstOrNull;
          if (matchingOrder != null) {
            _activeProductionOrder = matchingOrder;
            _activeTargetEggs = matchingOrder.plannedQty;
            await _persistOrderMetadataForBatch(
              batchId: _activeBatch!.id,
              orderId: matchingOrder.id,
              targetEggs: matchingOrder.plannedQty,
            );
            if (!_activeOrderController.isClosed) {
              _activeOrderController.add(_activeProductionOrder);
            }
            if (!_targetEggsController.isClosed) {
              _targetEggsController.add(_activeTargetEggs);
            }
            _scheduleRemoteOrderProgressSync();
          }
        }
        return _availableProductionOrders;
      }

      // Abertura automática da produção do dia quando há OP ativa/planejada para hoje
      if (autoStartIfIdle && !_manualClosedToday && orders.isNotEmpty) {
        final now = DateTime.now();
        final candidate =
            orders.where((o) => o.isInProgress).firstOrNull ??
            orders.where((o) => o.isScheduledForDate(now)).firstOrNull;
        if (candidate != null) {
          await startBatchFromProductionOrder(order: candidate);
        }
      }

      return _availableProductionOrders;
    },
    tag: 'ProductionRepository.refreshProductionOrdersFromSupabase',
  );

  /// Busca os produtos ativos da tabela `public.products` no Supabase e
  /// atualiza o cache local no SQLite (sem dados mockados).
  Future<Result<List<ProductModel>>> refreshProductsFromSupabase() =>
      Result.catchInAsync(
        fn: () async {
          final remote = remoteDatasource;
          if (remote == null) {
            final localRes = await _dao.getActiveProducts();
            if (localRes.isOk) {
              _availableProducts = localRes.valueOrThrow;
              if (!_productsController.isClosed) {
                _productsController.add(_availableProducts);
              }
            }
            return _availableProducts;
          }

          _isSyncingProducts = true;
          _lastProductsSyncError = null;
          if (!_productsLoadingController.isClosed) {
            _productsLoadingController.add(true);
          }
          if (!_productsErrorController.isClosed) {
            _productsErrorController.add(null);
          }

          try {
            final remoteProducts = await remote.fetchActiveProducts();
            final syncRes = await _dao.syncProductsFromSupabase(remoteProducts);
            if (syncRes.isOk) {
              _availableProducts = syncRes.valueOrThrow;
              if (!_productsController.isClosed) {
                _productsController.add(_availableProducts);
              }

              // Se o lote ativo pertence a um dos produtos atualizados, sincroniza seus metadados
              if (_activeBatch != null) {
                final updatedProd = _availableProducts
                    .where((p) => p.id == _activeBatch!.product.id)
                    .firstOrNull;
                if (updatedProd != null) {
                  _activeBatch = _activeBatch!.copyWith(product: updatedProd);
                  if (!_activeBatchController.isClosed) {
                    _activeBatchController.add(_activeBatch);
                  }
                }
              }
            }
            return _availableProducts;
          } catch (e) {
            _lastProductsSyncError =
                'Não foi possível buscar produtos no Supabase.';
            if (!_productsErrorController.isClosed) {
              _productsErrorController.add(_lastProductsSyncError);
            }
            // Mantém os produtos já sincronizados no SQLite local caso esteja offline
            final localRes = await _dao.getActiveProducts();
            if (localRes.isOk) {
              _availableProducts = localRes.valueOrThrow;
              if (!_productsController.isClosed) {
                _productsController.add(_availableProducts);
              }
            }
            rethrow;
          } finally {
            _isSyncingProducts = false;
            if (!_productsLoadingController.isClosed) {
              _productsLoadingController.add(false);
            }
          }
        },
        tag: 'ProductionRepository.refreshProductsFromSupabase',
      );

  void _scheduleMidnightTimer() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final duration = tomorrow.difference(now) + const Duration(seconds: 1);

    _midnightTimer = Timer(duration, () async {
      await checkAndCloseExpiredBatches();
      await refreshDailyAccounting();
      _scheduleMidnightTimer();
    });
  }

  /// Verifica se virou o dia e finaliza automaticamente lotes pendentes
  Future<Result<int>> checkAndCloseExpiredBatches() async {
    await _flushBuffer();

    final result = await _dao.autoCloseExpiredBatches();
    if (result.isOk && result.valueOrThrow > 0) {
      if (_activeBatch != null && !_isToday(_activeBatch!.startedAt)) {
        _activeBatch = null;
        _activeProductionOrder = null;
        _activeTargetEggs = 0;
        _activeBatchNetCount = 0;
        _activeBatchUncountedDiscardOffset = 0;
        _uncountedDiscardOffset = 0;
        _closedBatchesCompletedBoxesToday = 0;
        _closedBatchesNetTodayByProduct.clear();
        _closedBatchesBoxesTodayByProduct.clear();
        if (!_activeBatchController.isClosed) {
          _activeBatchController.add(null);
        }
        if (!_carryOverUnitsController.isClosed) {
          _carryOverUnitsController.add(0);
        }
        if (!_activeBatchNetCountController.isClosed) {
          _activeBatchNetCountController.add(0);
        }
        if (!_activeOrderController.isClosed) {
          _activeOrderController.add(null);
        }
        if (!_targetEggsController.isClosed) {
          _targetEggsController.add(0);
        }
      }
    }
    return result;
  }

  void _startHardwareListener() {
    _wsSubscription?.cancel();
    _wsSubscription = _wsService.rawDataStream.listen((data) {
      if (data is HitRawData) {
        _handleHardwarePulse(data.totalCount, isDirectHit: true);
      } else if (data is TelemetryRawData) {
        if (data.room != null) {
          _currentRoom = data.room;
          if (!_roomController.isClosed) {
            _roomController.add(_currentRoom);
          }
          _maybeLogRoomSnapshotEvent(data.room!, DateTime.now());
        }
        if (_lastBootId != null && data.bootId != _lastBootId) {
          _lastHardwareCount = null;
        }
        _lastBootId = data.bootId;
        _handleHardwarePulse(data.totalCount, isDirectHit: false);
      }
    });
  }

  /// Persiste amostras climáticas significativas da sala (`room_events_table`) quando há lote ativo:
  /// - Variação >= 0.5 °C ou >= 3.0% UR (com intervalo mínimo de 30s)
  /// - Ou snapshot periódico a cada 5 minutos (300s)
  void _maybeLogRoomSnapshotEvent(RoomRawData room, DateTime now) {
    final batchId = _activeBatch?.id;
    if (batchId == null) return;

    final tempDiff = _lastLoggedRoomTemp != null
        ? (room.temp - _lastLoggedRoomTemp!).abs()
        : double.infinity;
    final humDiff = _lastLoggedRoomHumidity != null
        ? (room.humidity - _lastLoggedRoomHumidity!).abs()
        : double.infinity;
    final elapsedSec = _lastLoggedRoomAt != null
        ? now.difference(_lastLoggedRoomAt!).inSeconds
        : 99999;

    final isSignificantShift =
        (tempDiff >= 0.5 || humDiff >= 3.0) && elapsedSec >= 30;
    final isPeriodicDue = elapsedSec >= 300;

    if (_lastLoggedRoomAt == null || isSignificantShift || isPeriodicDue) {
      _lastLoggedRoomTemp = room.temp;
      _lastLoggedRoomHumidity = room.humidity;
      _lastLoggedRoomAt = now;
      unawaited(
        _dao.logRoomEvent(
          batchId: batchId,
          temperature: room.temp,
          humidity: room.humidity,
          recordedAt: now,
        ),
      );
    }
  }

  /// Processa pulso de contagem recebido do hardware com máxima segurança e velocidade (0ms Hot Path)
  void _handleHardwarePulse(int rawHardwareCount, {required bool isDirectHit}) {
    final now = DateTime.now();

    if (_activeBatch != null && !_isToday(_activeBatch!.startedAt)) {
      checkAndCloseExpiredBatches();
      refreshDailyAccounting();
      return;
    }

    int delta = 0;
    if (_lastHardwareCount == null) {
      _lastHardwareCount = rawHardwareCount;
      delta = isDirectHit ? 1 : 0;
    } else if (rawHardwareCount >= _lastHardwareCount!) {
      delta = rawHardwareCount - _lastHardwareCount!;
      if (isDirectHit && delta == 0) {
        delta = 1;
      }
    } else {
      delta = rawHardwareCount > 0 ? rawHardwareCount : (isDirectHit ? 1 : 0);
    }

    _lastHardwareCount = rawHardwareCount;

    if (_activeBatch == null) {
      if (delta > 0 && !_conveyorWithoutBatchController.isClosed) {
        _conveyorWithoutBatchController.add(true);
      }
      return;
    }

    if (!_conveyorWithoutBatchController.isClosed) {
      _conveyorWithoutBatchController.add(false);
    }

    if (delta > 0) {
      final boxCap = _activeBatch!.product.defaultBoxCapacity > 0
          ? _activeBatch!.product.defaultBoxCapacity
          : 50;

      final updatedActual = _activeBatch!.actualQuantity + delta;
      _activeBatch = _activeBatch!.copyWith(actualQuantity: updatedActual);
      if (!_activeBatchController.isClosed) {
        _activeBatchController.add(_activeBatch);
      }

      _activeBatchNetCount = (_activeBatchNetCount + delta).clamp(0, 99999999);
      if (!_activeBatchNetCountController.isClosed) {
        _activeBatchNetCountController.add(_activeBatchNetCount);
      }

      final activeProdId = _activeBatch!.product.id;
      final newDailyGross = _currentAccounting.grossCount + delta;
      final newDailyNet =
          (newDailyGross +
                  _uncountedDiscardOffset -
                  _currentAccounting.discardsCount)
              .clamp(0, 99999999);
      final carryOver = currentActiveCarryOverUnits.clamp(0, boxCap - 1);
      final activeBoxes = (_activeBatchNetCount + carryOver) ~/ boxCap;
      final closedProdNet = _closedBatchesNetTodayByProduct[activeProdId] ?? 0;
      final closedProdBoxes =
          _closedBatchesBoxesTodayByProduct[activeProdId] ?? 0;
      final nextNetByProd = {
        ..._currentAccounting.netByProductId,
        activeProdId: closedProdNet + _activeBatchNetCount,
      };
      final nextBoxesByProd = {
        ..._currentAccounting.completedBoxesByProductId,
        activeProdId: closedProdBoxes + activeBoxes,
      };
      _currentAccounting = _currentAccounting.copyWith(
        grossCount: newDailyGross,
        netCount: newDailyNet,
        completedBoxes: _closedBatchesCompletedBoxesToday + activeBoxes,
        netByProductId: nextNetByProd,
        completedBoxesByProductId: nextBoxesByProd,
      );
      if (!_dailyAccountingController.isClosed) {
        _dailyAccountingController.add(_currentAccounting);
      }
      _recomputeAndEmitLiveTargets(onlyProductId: activeProdId);

      if (!_hitEventController.isClosed) {
        _hitEventController.add((
          rawHardwareCount: rawHardwareCount,
          delta: delta,
          isDirectHit: isDirectHit,
        ));
      }

      _queueHitForPersistence(_activeBatch!.id, updatedActual, now);
      _scheduleRemoteOrderProgressSync();
    }
  }

  void _queueHitForPersistence(
    String batchId,
    int hardwareCount,
    DateTime timestamp,
  ) {
    _hitBuffer.add((
      batchId: batchId,
      hardwareCount: hardwareCount,
      timestamp: timestamp,
    ));

    if (_hitBuffer.length >= 10) {
      _flushBuffer();
    } else {
      // Atualiza imediatamente o progresso parcial no SQLite para que qualquer
      // saída abrupta do app antes do flush do buffer preserve a contagem exata
      unawaited(
        _dao.updateBatchProgress(
          batchId: batchId,
          actualHardwareCount: hardwareCount,
        ),
      );
      _bufferFlushTimer ??= Timer(
        const Duration(milliseconds: 1500),
        _flushBuffer,
      );
    }
  }

  Future<void> _flushBuffer() async {
    _bufferFlushTimer?.cancel();
    _bufferFlushTimer = null;

    if (_hitBuffer.isEmpty) {
      if (_activeBatch != null) {
        await _dao.updateBatchProgress(
          batchId: _activeBatch!.id,
          actualHardwareCount: _activeBatch!.actualQuantity,
        );
      }
      return;
    }

    final hitsToWrite =
        List<({String batchId, int hardwareCount, DateTime timestamp})>.from(
          _hitBuffer,
        );
    _hitBuffer.clear();

    final lastHit = hitsToWrite.last;
    final resolvedCount =
        (_activeBatch != null && _activeBatch!.id == lastHit.batchId)
        ? max(lastHit.hardwareCount, _activeBatch!.actualQuantity)
        : lastHit.hardwareCount;

    await _dao.batchLogTimelineHits(hitsToWrite);
    await _dao.updateBatchProgress(
      batchId: lastHit.batchId,
      actualHardwareCount: resolvedCount,
    );
  }

  /// Consulta quantos ovos sobraram na última caixa aberta do lote anterior do mesmo produto,
  /// usando OPs anteriores do Supabase como fallback apenas quando não houver lote local.
  Future<Result<({int carryOverUnits, String? sourceProductName})>>
  getLastOpenBoxRemainder({
    String? productId,
    int? targetBoxCapacity,
    String? excludeOrderId,
  }) => Result.catchInAsync(
    fn: () async {
      if (productId == null || productId.trim().isEmpty) {
        return (carryOverUnits: 0, sourceProductName: null);
      }

      final localRes = await _dao.getLastOpenBoxRemainder(
        productId: productId,
        targetBoxCapacity: targetBoxCapacity,
        legacyCarryOverByBatchId: _carryOverByBatchId,
      );
      if (localRes.isOk) {
        final localVal = localRes.valueOrThrow;
        if (localVal.hasLocalHistory) {
          return (
            carryOverUnits: localVal.carryOverUnits,
            sourceProductName: localVal.sourceProductName,
          );
        }
      }

      // Fallback: se não há lote local concluído deste produto no Kiosk,
      // consulta a última OP anterior com produção registrada no Supabase.
      final remote = remoteDatasource;
      if (remote != null) {
        final prevOrder = await remote.fetchLatestPreviousOrderWithProduction(
          productId: productId,
          excludeOrderId: excludeOrderId,
        );
        if (prevOrder != null && prevOrder.actualQty > 0) {
          final cap =
              targetBoxCapacity ??
              (prevOrder.product.defaultBoxCapacity > 0
                  ? prevOrder.product.defaultBoxCapacity
                  : 50);
          final rem = cap > 0 ? (prevOrder.actualQty % cap) : 0;
          return (
            carryOverUnits: rem,
            sourceProductName: prevOrder.product.name,
          );
        }
      }

      return (carryOverUnits: 0, sourceProductName: null);
    },
    tag: 'ProductionRepository.getLastOpenBoxRemainder',
  );

  Future<void> _persistCarryOverForBatch(
    String batchId,
    int carryOverUnits,
  ) async {
    if (carryOverUnits <= 0) {
      _carryOverByBatchId.remove(batchId);
    } else {
      _carryOverByBatchId[batchId] = carryOverUnits;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (carryOverUnits > 0) {
        await prefs.setInt('batch_carry_over_$batchId', carryOverUnits);
      } else {
        await prefs.remove('batch_carry_over_$batchId');
      }
    } catch (_) {}
  }

  Future<void> _restoreCarryOverForBatch(String batchId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt('batch_carry_over_$batchId') ?? 0;
      if (saved > 0) {
        _carryOverByBatchId[batchId] = saved;
      }
    } catch (_) {}
  }

  String _todayIsoDate() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> _persistManualClosedFlag(bool closed) async {
    _manualClosedToday = closed;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (closed) {
        await prefs.setString('kiosk_manual_closed_date', _todayIsoDate());
      } else {
        await prefs.remove('kiosk_manual_closed_date');
      }
    } catch (_) {}
  }

  Future<void> _restoreManualClosedFlag() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedDate = prefs.getString('kiosk_manual_closed_date');
      _manualClosedToday = savedDate == _todayIsoDate();
    } catch (_) {
      _manualClosedToday = false;
    }
  }

  Future<void> _persistOrderMetadataForBatch({
    required String batchId,
    String? orderId,
    required int targetEggs,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (orderId != null && orderId.isNotEmpty) {
        await prefs.setString('batch_order_id_$batchId', orderId);
      } else {
        await prefs.remove('batch_order_id_$batchId');
      }
      if (targetEggs > 0) {
        await prefs.setInt('batch_target_eggs_$batchId', targetEggs);
      } else {
        await prefs.remove('batch_target_eggs_$batchId');
      }
    } catch (_) {}
  }

  Future<void> _restoreOrderMetadataForBatch(String batchId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedTarget = prefs.getInt('batch_target_eggs_$batchId') ?? 0;
      final savedOrderId = prefs.getString('batch_order_id_$batchId');
      _activeTargetEggs = savedTarget;
      if (savedOrderId != null && savedOrderId.isNotEmpty) {
        final match = _availableProductionOrders
            .where((o) => o.id == savedOrderId)
            .firstOrNull;
        if (match != null) {
          _activeProductionOrder = match;
        }
      }
    } catch (_) {}
  }

  void _scheduleRemoteOrderProgressSync({bool immediate = false}) {
    final order = _activeProductionOrder;
    final orderId = order?.id;
    final remote = remoteDatasource;
    if (order == null || orderId == null || orderId.isEmpty || remote == null) {
      return;
    }

    _orderProgressSyncTimer?.cancel();
    void dispatchUpdate() {
      final currentOrder = _activeProductionOrder;
      final currentOrderId = currentOrder?.id;
      if (currentOrder == null ||
          currentOrderId == null ||
          currentOrderId.isEmpty) {
        return;
      }
      final prodId = currentOrder.product.id;
      final prodNet = _currentAccounting.netForProduct(prodId);
      final prodScrap = _currentAccounting.discardsForProduct(prodId);
      final shouldMarkInProgress = currentOrder.isPlanned;
      if (shouldMarkInProgress) {
        _activeProductionOrder = currentOrder.copyWith(
          status: 'em_processo',
          startedAt: currentOrder.startedAt ?? DateTime.now(),
        );
        if (!_activeOrderController.isClosed) {
          _activeOrderController.add(_activeProductionOrder);
        }
      }
      unawaited(
        remote.updateProductionOrderProgress(
          orderId: currentOrderId,
          actualQty: prodNet,
          scrapQty: prodScrap,
          markInProgress: shouldMarkInProgress,
        ),
      );
    }

    if (immediate) {
      dispatchUpdate();
      return;
    }

    _orderProgressSyncTimer = Timer(const Duration(seconds: 2), dispatchUpdate);
  }

  /// Inicia ou troca a produção do dia a partir de uma Ordem de Produção (`ProductionOrderModel`),
  /// herdando o produto, a quantidade planejada (`plannedQty`) como Meta do Dia e aplicando
  /// automaticamente por padrão a sobra da caixa anterior do mesmo produto (quando `carryOverUnits == null`).
  Future<Result<ProductionBatchModel>> startBatchFromProductionOrder({
    required ProductionOrderModel order,
    int? carryOverUnits,
  }) => Result.catchInAsync(
    fn: () async {
      // Sincroniza o produto da OP no SQLite local para satisfazer a FK de production_batches
      await _dao.syncProductsFromSupabase([order.product]);

      final current = _activeBatch ?? (await _dao.getActiveBatch()).valueOrNull;
      if (current != null) {
        if (current.product.id == order.product.id) {
          _activeProductionOrder = order;
          _activeTargetEggs = order.plannedQty;
          await _persistOrderMetadataForBatch(
            batchId: current.id,
            orderId: order.id,
            targetEggs: order.plannedQty,
          );
          if (!_activeOrderController.isClosed) {
            _activeOrderController.add(_activeProductionOrder);
          }
          if (!_targetEggsController.isClosed) {
            _targetEggsController.add(_activeTargetEggs);
          }
          _scheduleRemoteOrderProgressSync(immediate: true);
          unawaited(
            refreshProductionTargetsFromSupabase(
              linkedCampaignPlanId: order.campaignPlanId,
            ),
          );
          return current;
        }
        final closeRes = await closeActiveBatch(
          batch: current,
          markManualClose: false,
        );
        if (closeRes.isError) {
          throw closeRes.errorOrThrow;
        }
      }

      final startRes = await startProductionBatch(
        product: order.product,
        carryOverUnits: carryOverUnits,
        productionOrder: order,
        targetEggs: order.plannedQty,
      );
      if (startRes.isError) {
        throw startRes.errorOrThrow;
      }
      return startRes.valueOrThrow;
    },
    tag: 'ProductionRepository.startBatchFromProductionOrder',
  );

  /// Inicia um novo lote de produção para um produto real.
  /// [carryOverUnits]: quando `null` (padrão), detecta e aplica automaticamente a sobra da última caixa aberta do mesmo produto.
  /// [productionOrder]: OP opcional que originou o lote e define sua meta planejada.
  /// [targetEggs]: meta opcional de ovos para o dia (se 0 e houver OP do produto para hoje, herda da OP).
  /// Regra de negócio: proibido iniciar outro produto sem antes encerrar o lote atual.
  Future<Result<ProductionBatchModel>> startProductionBatch({
    required ProductModel product,
    int? carryOverUnits,
    ProductionOrderModel? productionOrder,
    int? targetEggs,
  }) => Result.catchInAsync(
    fn: () async {
      await checkAndCloseExpiredBatches();

      final activeResult = await _dao.getActiveBatch();
      if (_activeBatch != null ||
          (activeResult.isOk && activeResult.valueOrThrow != null)) {
        throw BaseException(
          error: 'Encerre o lote atual antes de iniciar outro produto.',
          stackTrace: StackTrace.current,
          tag: 'ProductionRepository.startProductionBatch',
        );
      }

      final boxCap = product.defaultBoxCapacity > 0
          ? product.defaultBoxCapacity
          : 50;

      // Se nenhuma OP foi passada explicitamente, verifica se há uma OP do dia para este mesmo produto
      final now = DateTime.now();
      final resolvedOrder =
          productionOrder ??
          _availableProductionOrders
              .where(
                (o) =>
                    o.product.id == product.id && o.isScheduledForDate(now),
              )
              .firstOrNull;
      final resolvedTarget =
          (targetEggs != null && targetEggs > 0)
          ? targetEggs
          : (resolvedOrder?.plannedQty ??
                (_rawTargetsByProductId[product.id]?.todayPlannedQty ?? 0));

      int resolvedCarry = carryOverUnits ?? 0;
      if (carryOverUnits == null) {
        final remRes = await getLastOpenBoxRemainder(
          productId: product.id,
          targetBoxCapacity: boxCap,
          excludeOrderId: resolvedOrder?.id,
        );
        resolvedCarry = remRes.valueOrNull?.carryOverUnits ?? 0;
      }
      final safeCarryOver = resolvedCarry.clamp(0, boxCap > 1 ? boxCap - 1 : 0);

      final result = await _dao.startBatch(
        product: product,
        currentHardwareCount: _lastHardwareCount,
        carryOverUnits: safeCarryOver,
      );

      if (result.isError) {
        throw result.errorOrThrow;
      }

      _activeBatch = result.valueOrThrow;
      _activeProductionOrder = resolvedOrder;
      _activeTargetEggs = resolvedTarget;
      _activeBatchNetCount = 0;
      _activeBatchUncountedDiscardOffset = 0;
      _lastHardwareCount = _activeBatch!.actualQuantity;
      await _persistManualClosedFlag(false);
      await _persistCarryOverForBatch(_activeBatch!.id, safeCarryOver);
      await _persistOrderMetadataForBatch(
        batchId: _activeBatch!.id,
        orderId: resolvedOrder?.id,
        targetEggs: resolvedTarget,
      );

      if (!_activeBatchController.isClosed) {
        _activeBatchController.add(_activeBatch);
      }
      if (!_carryOverUnitsController.isClosed) {
        _carryOverUnitsController.add(safeCarryOver);
      }
      if (!_activeBatchNetCountController.isClosed) {
        _activeBatchNetCountController.add(0);
      }
      if (!_activeOrderController.isClosed) {
        _activeOrderController.add(_activeProductionOrder);
      }
      if (!_targetEggsController.isClosed) {
        _targetEggsController.add(_activeTargetEggs);
      }
      if (!_conveyorWithoutBatchController.isClosed) {
        _conveyorWithoutBatchController.add(false);
      }

      // Garante que o produto selecionado conste na lista em memória
      if (!_availableProducts.any((p) => p.id == product.id)) {
        _availableProducts = [..._availableProducts, product];
        if (!_productsController.isClosed) {
          _productsController.add(_availableProducts);
        }
      }

      await refreshDailyAccounting();
      _scheduleRemoteOrderProgressSync(immediate: true);
      if (resolvedOrder?.campaignPlanId != null) {
        unawaited(
          refreshProductionTargetsFromSupabase(
            linkedCampaignPlanId: resolvedOrder!.campaignPlanId,
          ),
        );
      }
      return _activeBatch!;
    },
    tag: 'ProductionRepository.startProductionBatch',
  );

  /// Troca o produto ativo do dia: fecha o lote do produto anterior com a contagem até
  /// o momento e abre imediatamente o novo lote com o produto selecionado (aplicando
  /// automaticamente a sobra anterior do novo produto quando `carryOverUnits == null`).
  Future<Result<ProductionBatchModel>> switchActiveBatchProduct({
    required ProductModel newProduct,
    int? carryOverUnits,
    ProductionOrderModel? productionOrder,
    int? targetEggs,
  }) => Result.catchInAsync(
    fn: () async {
      await checkAndCloseExpiredBatches();

      final current = _activeBatch ?? (await _dao.getActiveBatch()).valueOrNull;
      if (current != null) {
        if (current.product.id == newProduct.id &&
            (productionOrder == null ||
                productionOrder.id == _activeProductionOrder?.id)) {
          return current;
        }
        final closeRes = await closeActiveBatch(
          batch: current,
          markManualClose: false,
        );
        if (closeRes.isError) {
          throw closeRes.errorOrThrow;
        }
      }

      final startRes = await startProductionBatch(
        product: newProduct,
        carryOverUnits: carryOverUnits,
        productionOrder: productionOrder,
        targetEggs: targetEggs,
      );
      if (startRes.isError) {
        throw startRes.errorOrThrow;
      }
      return startRes.valueOrThrow;
    },
    tag: 'ProductionRepository.switchActiveBatchProduct',
  );

  /// Ajusta em tempo real a sobra da 1ª caixa (`carryOverUnits`) do lote ativo (ou zera para voltar ao normal 0/capacidade),
  /// persistindo no SQLite para manter o encadeamento exato dos próximos dias/operações.
  Future<Result<Unit>> updateActiveBatchCarryOver(int carryOverUnits) =>
      Result.catchInAsync(
        fn: () async {
          final current = _activeBatch;
          if (current == null) {
            throw BaseException(
              error: 'Nenhum lote ativo para ajustar a primeira caixa.',
              stackTrace: StackTrace.current,
              tag: 'ProductionRepository.updateActiveBatchCarryOver',
            );
          }

          final boxCap = current.product.defaultBoxCapacity > 0
              ? current.product.defaultBoxCapacity
              : 50;
          final safeCarry = carryOverUnits.clamp(
            0,
            boxCap > 1 ? boxCap - 1 : 0,
          );

          final dbRes = await _dao.updateBatchCarryOver(
            batchId: current.id,
            carryOverUnits: safeCarry,
          );
          if (dbRes.isError) {
            throw dbRes.errorOrThrow;
          }

          _activeBatch = current.copyWith(carryOverUnits: safeCarry);
          await _persistCarryOverForBatch(current.id, safeCarry);

          if (!_activeBatchController.isClosed) {
            _activeBatchController.add(_activeBatch);
          }
          if (!_carryOverUnitsController.isClosed) {
            _carryOverUnitsController.add(safeCarry);
          }

          await refreshDailyAccounting();
          return unit;
        },
        tag: 'ProductionRepository.updateActiveBatchCarryOver',
      );

  /// Fecha manualmente o lote ativo
  Future<Result<Unit>> closeActiveBatch({
    ProductionBatchModel? batch,
    bool markManualClose = true,
  }) => Result.catchInAsync(
    fn: () async {
      final targetBatch = batch ?? _activeBatch;
      if (targetBatch == null) return unit;

      await _flushBuffer();
      _scheduleRemoteOrderProgressSync(immediate: true);

      final result = await _dao.closeBatch(batch: targetBatch);
      if (result.isError) {
        throw result.errorOrThrow;
      }

      if (markManualClose) {
        await _persistManualClosedFlag(true);
      }

      if (_activeBatch?.id == targetBatch.id) {
        _activeBatch = null;
        _activeProductionOrder = null;
        _activeTargetEggs = 0;
        _activeBatchNetCount = 0;
        _activeBatchUncountedDiscardOffset = 0;
        if (!_activeBatchController.isClosed) {
          _activeBatchController.add(null);
        }
        if (!_carryOverUnitsController.isClosed) {
          _carryOverUnitsController.add(0);
        }
        if (!_activeBatchNetCountController.isClosed) {
          _activeBatchNetCountController.add(0);
        }
        if (!_activeOrderController.isClosed) {
          _activeOrderController.add(null);
        }
        if (!_targetEggsController.isClosed) {
          _targetEggsController.add(0);
        }
      }

      await refreshDailyAccounting();
      return unit;
    },
    tag: 'ProductionRepository.closeActiveBatch',
  );

  /// Registra ajuste (quebra/descarte com deltaQty < 0 ou adição manual com deltaQty > 0)
  /// com atualização imediata em memória (0ms Hot Path).
  Future<Result<Unit>> registerAdjustment({
    required String batchId,
    required int deltaQty,
    required AdjustmentReasonEnum reason,
    String? observation,
  }) async {
    await _flushBuffer();

    final boxCap =
        (_activeBatch?.product.defaultBoxCapacity ?? 50) > 0
            ? (_activeBatch?.product.defaultBoxCapacity ?? 50)
            : 50;
    final carryOver = currentActiveCarryOverUnits.clamp(0, boxCap - 1);
    final isForActiveBatch = _activeBatch?.id == batchId;

    if (deltaQty < 0) {
      final addedDiscards = deltaQty.abs();
      final excessOverNet = max(0, addedDiscards - _currentAccounting.netCount);
      _uncountedDiscardOffset += excessOverNet;

      if (isForActiveBatch) {
        final batchExcess = max(0, addedDiscards - _activeBatchNetCount);
        _activeBatchUncountedDiscardOffset += batchExcess;
        _activeBatchNetCount = (_activeBatchNetCount - addedDiscards).clamp(
          0,
          99999999,
        );
      }

      final activeProdId = _activeBatch?.product.id;
      final updatedDiscards = _currentAccounting.discardsCount + addedDiscards;
      final updatedNet =
          (_currentAccounting.netCount - addedDiscards).clamp(0, 99999999);
      final activeBoxes = isForActiveBatch
          ? ((_activeBatchNetCount + carryOver) ~/ boxCap)
          : 0;
      final nextNetByProd = (isForActiveBatch && activeProdId != null)
          ? {
              ..._currentAccounting.netByProductId,
              activeProdId:
                  (_closedBatchesNetTodayByProduct[activeProdId] ?? 0) +
                  _activeBatchNetCount,
            }
          : _currentAccounting.netByProductId;
      final nextDiscardsByProd = (isForActiveBatch && activeProdId != null)
          ? {
              ..._currentAccounting.discardsByProductId,
              activeProdId:
                  (_currentAccounting.discardsForProduct(activeProdId)) +
                  addedDiscards,
            }
          : _currentAccounting.discardsByProductId;
      final nextBoxesByProd = (isForActiveBatch && activeProdId != null)
          ? {
              ..._currentAccounting.completedBoxesByProductId,
              activeProdId:
                  (_closedBatchesBoxesTodayByProduct[activeProdId] ?? 0) +
                  activeBoxes,
            }
          : _currentAccounting.completedBoxesByProductId;
      _currentAccounting = _currentAccounting.copyWith(
        discardsCount: updatedDiscards,
        netCount: updatedNet,
        completedBoxes: isForActiveBatch
            ? (_closedBatchesCompletedBoxesToday + activeBoxes)
            : _currentAccounting.completedBoxes,
        netByProductId: nextNetByProd,
        discardsByProductId: nextDiscardsByProd,
        completedBoxesByProductId: nextBoxesByProd,
      );
    } else if (deltaQty > 0) {
      if (isForActiveBatch) {
        _activeBatchNetCount = (_activeBatchNetCount + deltaQty).clamp(
          0,
          99999999,
        );
      }
      final activeProdId = _activeBatch?.product.id;
      final updatedGross = _currentAccounting.grossCount + deltaQty;
      final updatedNet = (_currentAccounting.netCount + deltaQty).clamp(
        0,
        99999999,
      );
      final activeBoxes = isForActiveBatch
          ? ((_activeBatchNetCount + carryOver) ~/ boxCap)
          : 0;
      final nextNetByProd = (isForActiveBatch && activeProdId != null)
          ? {
              ..._currentAccounting.netByProductId,
              activeProdId:
                  (_closedBatchesNetTodayByProduct[activeProdId] ?? 0) +
                  _activeBatchNetCount,
            }
          : _currentAccounting.netByProductId;
      final nextBoxesByProd = (isForActiveBatch && activeProdId != null)
          ? {
              ..._currentAccounting.completedBoxesByProductId,
              activeProdId:
                  (_closedBatchesBoxesTodayByProduct[activeProdId] ?? 0) +
                  activeBoxes,
            }
          : _currentAccounting.completedBoxesByProductId;
      _currentAccounting = _currentAccounting.copyWith(
        grossCount: updatedGross,
        netCount: updatedNet,
        completedBoxes: isForActiveBatch
            ? (_closedBatchesCompletedBoxesToday + activeBoxes)
            : _currentAccounting.completedBoxes,
        netByProductId: nextNetByProd,
        completedBoxesByProductId: nextBoxesByProd,
      );
    }
    if (isForActiveBatch && !_activeBatchNetCountController.isClosed) {
      _activeBatchNetCountController.add(_activeBatchNetCount);
    }
    if (!_dailyAccountingController.isClosed) {
      _dailyAccountingController.add(_currentAccounting);
    }
    if (isForActiveBatch && _activeBatch != null) {
      _recomputeAndEmitLiveTargets(onlyProductId: _activeBatch!.product.id);
    }

    final result = await _dao.addAdjustment(
      batchId: batchId,
      deltaQty: deltaQty,
      reason: reason,
      observation: observation,
    );

    if (result.isOk) {
      await refreshDailyAccounting();
      _scheduleRemoteOrderProgressSync();
    }
    return result;
  }

  /// Busca e atualiza a contabilidade diária de ovos
  Future<Result<DailyProductionAccountingModel>> refreshDailyAccounting({
    DateTime? date,
  }) async {
    if (_isDisposed) {
      return Result.ok(_currentAccounting);
    }
    final isTodayQuery = date == null || _isToday(date);
    final result = await _dao.getDailyAccounting(
      date: date,
      carryOverByBatchId: _carryOverByBatchId,
      activeBatchId: isTodayQuery ? _activeBatch?.id : null,
      activeBatchUncountedDiscardOffset: isTodayQuery
          ? _activeBatchUncountedDiscardOffset
          : 0,
    );
    if (_isDisposed) {
      return Result.ok(_currentAccounting);
    }
    if (result.isOk) {
      var accounting = result.valueOrThrow;
      final boxCap =
          (_activeBatch?.product.defaultBoxCapacity ?? 50) > 0
              ? (_activeBatch?.product.defaultBoxCapacity ?? 50)
              : 50;
      final carryOver = currentActiveCarryOverUnits.clamp(0, boxCap - 1);

      final resolvedGross = (_hitBuffer.isNotEmpty &&
              _currentAccounting.grossCount > accounting.grossCount)
          ? _currentAccounting.grossCount
          : accounting.grossCount;

      final resolvedNet =
          (resolvedGross + _uncountedDiscardOffset - accounting.discardsCount)
              .clamp(0, 99999999);

      int totalBoxes = accounting.completedBoxes;
      var resolvedNetByProd = Map<String, int>.from(accounting.netByProductId);
      var resolvedBoxesByProd = Map<String, int>.from(
        accounting.completedBoxesByProductId,
      );

      if (_activeBatch != null && isTodayQuery) {
        final activeProdId = _activeBatch!.product.id;
        final activeLiveBoxes = (_activeBatchNetCount + carryOver) ~/ boxCap;
        if (_hitBuffer.isEmpty) {
          _closedBatchesCompletedBoxesToday = max(
            0,
            accounting.completedBoxes - activeLiveBoxes,
          );
          _closedBatchesNetTodayByProduct
            ..clear()
            ..addAll(accounting.netByProductId);
          _closedBatchesNetTodayByProduct[activeProdId] = max(
            0,
            (accounting.netByProductId[activeProdId] ?? 0) -
                _activeBatchNetCount,
          );
          _closedBatchesBoxesTodayByProduct
            ..clear()
            ..addAll(accounting.completedBoxesByProductId);
          _closedBatchesBoxesTodayByProduct[activeProdId] = max(
            0,
            (accounting.completedBoxesByProductId[activeProdId] ?? 0) -
                activeLiveBoxes,
          );
        }
        totalBoxes = max(
          accounting.completedBoxes,
          _closedBatchesCompletedBoxesToday + activeLiveBoxes,
        );
        resolvedNetByProd[activeProdId] = max(
          accounting.netByProductId[activeProdId] ?? 0,
          (_closedBatchesNetTodayByProduct[activeProdId] ?? 0) +
              _activeBatchNetCount,
        );
        resolvedBoxesByProd[activeProdId] = max(
          accounting.completedBoxesByProductId[activeProdId] ?? 0,
          (_closedBatchesBoxesTodayByProduct[activeProdId] ?? 0) +
              activeLiveBoxes,
        );
      } else if (isTodayQuery) {
        _closedBatchesCompletedBoxesToday = accounting.completedBoxes;
        _closedBatchesNetTodayByProduct
          ..clear()
          ..addAll(accounting.netByProductId);
        _closedBatchesBoxesTodayByProduct
          ..clear()
          ..addAll(accounting.completedBoxesByProductId);
      }

      accounting = accounting.copyWith(
        grossCount: resolvedGross,
        netCount: resolvedNet,
        completedBoxes: totalBoxes,
        netByProductId: resolvedNetByProd,
        completedBoxesByProductId: resolvedBoxesByProd,
      );

      _currentAccounting = accounting;
      if (!_dailyAccountingController.isClosed) {
        _dailyAccountingController.add(_currentAccounting);
      }
      if (isTodayQuery) {
        _recomputeAndEmitLiveTargets();
      }
    }
    return result;
  }

  bool _isToday(DateTime date) {
    final now = DateTime.now();
    return date.year == now.year &&
        date.month == now.month &&
        date.day == now.day;
  }

  void dispose() {
    _isDisposed = true;
    _wsSubscription?.cancel();
    _midnightTimer?.cancel();
    _bufferFlushTimer?.cancel();
    _orderProgressSyncTimer?.cancel();
    _flushBuffer();
    _activeBatchController.close();
    _hitEventController.close();
    _conveyorWithoutBatchController.close();
    _dailyAccountingController.close();
    _productsController.close();
    _productsLoadingController.close();
    _productsErrorController.close();
    _roomController.close();
    _carryOverUnitsController.close();
    _activeBatchNetCountController.close();
    _activeOrderController.close();
    _targetEggsController.close();
    _availableOrdersController.close();
    _productionTargetsController.close();
  }
}
