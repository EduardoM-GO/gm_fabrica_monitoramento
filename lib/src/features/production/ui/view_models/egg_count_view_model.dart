import 'dart:async';
import 'dart:math';

import 'package:gm_fabrica_monitoramento/src/core/exceptions/base_exception.dart';
import 'package:gm_fabrica_monitoramento/src/data/local/enum/adjustment_reason_enum.dart';
import 'package:gm_fabrica_monitoramento/src/data/services/audio_service.dart';
import 'package:gm_fabrica_monitoramento/src/data/websocket/raw_data/room_raw_data.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/daily_production_accounting_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/kiosk_production_target_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/product_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/production_batch_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/production_order_model.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/data/production_repository.dart';
import 'package:gm_fabrica_monitoramento/src/utils/result.dart';
import 'package:signals/signals.dart';

final class EggCountViewModel {
  final ProductionRepository _repository;
  final AudioService? _audioService;

  // --- Signals de Estado do Lote Ativo, Ordem de Produção (OP) & Produtos (Supabase -> SQLite) ---
  late final Signal<ProductionBatchModel?> activeBatch;
  late final Signal<ProductionOrderModel?> activeProductionOrder;
  late final Signal<List<ProductionOrderModel>> availableProductionOrders;
  late final Signal<List<ProductModel>> availableProducts;
  late final Signal<bool> isSyncingProducts;
  late final Signal<String?> productsSyncError;
  late final Computed<bool> hasActiveBatch;
  late final Computed<String> productName;
  late final Signal<int> defaultBoxCapacity;

  // --- Signals da Meta do Dia (usada exclusivamente para o Parabéns por produto) ---
  late final Signal<int> dailyTargetEggs;
  late final Computed<bool> hasDailyTarget;
  late final Computed<double> dailyTargetProgress;
  late final Computed<int> dailyTargetPercent;
  late final Computed<bool> isDailyTargetReached;
  late final Signal<bool> isCelebratingGoal;
  late final Signal<bool> isCelebratingCampaignTotal;

  // --- Signals de Produção Total / Campanha do Produto (Exibição Principal & Listagem) ---
  late final Signal<Map<String, KioskProductionTargetModel>>
  productionTargetsByProduct;
  late final Computed<String?> activeCampaignName;
  late final Computed<bool> hasActiveCampaign;
  late final Computed<KioskProductionTargetModel?> activeProductTarget;
  late final Computed<bool> hasProductTotalTarget;
  late final Computed<int> productTotalTargetQty;
  late final Computed<int> productTotalCompletedQty;
  late final Computed<int> productTotalRemainingQty;
  late final Computed<double> productTotalProgress;
  late final Computed<int> productTotalPercent;
  late final Computed<bool> isProductTotalTargetReached;

  // --- Signals de Contagem do Lote & Caixa ---
  late final Signal<int> batchManualAdditions;
  late final Signal<int> batchNetAdjustment;
  late final Signal<int> activeBatchNetCount;
  late final Signal<int> carryOverUnits;
  late final Computed<bool> hasCarryOver;
  late final Computed<int> firstBoxTargetCapacity;
  late final Computed<int> batchGrossCount;
  late final Computed<int> batchEffectiveCount;
  late final Computed<bool> isCompletingCarryOverBox;
  late final Computed<int> currentBoxTargetCapacity;
  late final Computed<int> currentBoxCount;
  late final Computed<double> boxProgress;
  late final Computed<int> batchCompletedBoxes;

  // --- Signals da Contabilidade Diária de Ovos ---
  late final Signal<int> dailyGrossCount;
  late final Signal<int> dailyDiscardsCount;
  late final Signal<int> dailyNetCount;
  late final Signal<int> dailyCompletedBoxes;
  late final Signal<Map<String, int>> dailyNetByProduct;
  late final Signal<Map<String, int>> dailyCompletedBoxesByProduct;
  late final Computed<int> activeProductTodayNetCount;
  late final Computed<int> activeProductTodayBoxes;

  // --- Signals de Telemetria, Sala e Alertas em Tempo Real (Micro-States) ---
  late final Signal<bool> isConveyorRunningWithoutBatch;
  late final Signal<bool> isHitAnimating;
  late final Signal<DateTime?> lastHitAt;
  late final Signal<int> lastHitSecondsAgo;
  late final Signal<int> lastHitDelta;
  late final Signal<String?> lastHitTransitionLabel;
  late final Signal<bool> isRapidPulseWarning;
  late final Signal<String?> rapidPulseWarningText;
  late final Computed<bool> isRecentHitHighlight;
  late final Computed<String?> lastHitConfirmationText;
  late final Signal<double> eggsPerMinute;
  late final Signal<RoomRawData?> roomTelemetry;
  late final Signal<String> roomSummaryText;
  late final Signal<bool> isRoomClimateAlert;

  // Inscrições e Timers internos
  StreamSubscription? _activeBatchSub;
  StreamSubscription? _activeOrderSub;
  StreamSubscription? _targetEggsSub;
  StreamSubscription? _availableOrdersSub;
  StreamSubscription? _hitEventSub;
  StreamSubscription? _conveyorAlertSub;
  StreamSubscription? _dailyAccountingSub;
  StreamSubscription? _productsSub;
  StreamSubscription? _productsLoadingSub;
  StreamSubscription? _productsErrorSub;
  StreamSubscription? _roomSub;
  StreamSubscription? _carryOverSub;
  StreamSubscription? _activeBatchNetSub;
  StreamSubscription? _productionTargetsSub;
  Timer? _hitAnimationTimer;
  Timer? _rapidPulseClearTimer;
  Timer? _speedTickerTimer;
  Timer? _goalCelebrationTimer;

  final List<DateTime> _recentHitTimestamps = [];
  final Set<String> _celebratedGoalKeys = {};
  int _lastCompletedBoxes = 0;
  bool _isDisposed = false;

  EggCountViewModel(this._repository, {this._audioService}) {
    _initSignals();
    _bindRepositoryStreams();
    _startSpeedTicker();
  }

  void _initSignals() {
    activeBatch = signal<ProductionBatchModel?>(_repository.currentActiveBatch);
    activeProductionOrder = signal<ProductionOrderModel?>(
      _repository.currentActiveProductionOrder,
    );
    availableProductionOrders = signal<List<ProductionOrderModel>>(
      _repository.currentAvailableProductionOrders,
    );
    availableProducts = signal<List<ProductModel>>(_repository.currentProducts);
    isSyncingProducts = signal<bool>(_repository.isSyncingProducts);
    productsSyncError = signal<String?>(_repository.lastProductsSyncError);
    hasActiveBatch = computed<bool>(() => activeBatch.value != null);
    productName = computed<String>(
      () => activeBatch.value?.product.name ?? 'Sem Lote Aberto',
    );

    defaultBoxCapacity = signal<int>(
      activeBatch.value?.product.defaultBoxCapacity ?? 50,
    );

    // Contagem do dia consolidada (inicializada com o cache do repositório)
    final initialAccounting = _repository.currentDailyAccounting;
    dailyGrossCount = signal<int>(initialAccounting.grossCount);
    dailyDiscardsCount = signal<int>(initialAccounting.discardsCount);
    dailyNetCount = signal<int>(initialAccounting.netCount);
    dailyCompletedBoxes = signal<int>(initialAccounting.completedBoxes);
    dailyNetByProduct = signal<Map<String, int>>(
      initialAccounting.netByProductId,
    );
    dailyCompletedBoxesByProduct = signal<Map<String, int>>(
      initialAccounting.completedBoxesByProductId,
    );
    activeProductTodayNetCount = computed<int>(() {
      final prodId = activeBatch.value?.product.id;
      if (prodId == null || prodId.isEmpty) return 0;
      return dailyNetByProduct.value[prodId] ?? 0;
    });
    activeProductTodayBoxes = computed<int>(() {
      final prodId = activeBatch.value?.product.id;
      if (prodId == null || prodId.isEmpty) return 0;
      return dailyCompletedBoxesByProduct.value[prodId] ?? 0;
    });

    // Metas totais / Campanha por produto (v_kiosk_campaign_production + reconciliação 0ms)
    productionTargetsByProduct =
        signal<Map<String, KioskProductionTargetModel>>(
          _repository.currentProductionTargetsByProduct,
        );
    activeCampaignName = computed<String?>(() {
      for (final target in productionTargetsByProduct.value.values) {
        final name = target.campaignName?.trim();
        if (target.hasCampaignTarget && name != null && name.isNotEmpty) {
          return name;
        }
      }
      return null;
    });
    hasActiveCampaign = computed<bool>(() => activeCampaignName.value != null);
    activeProductTarget = computed<KioskProductionTargetModel?>(() {
      final prodId = activeBatch.value?.product.id;
      if (prodId == null || prodId.isEmpty) return null;
      return productionTargetsByProduct.value[prodId];
    });
    hasProductTotalTarget = computed<bool>(() {
      final t = activeProductTarget.value;
      return hasActiveBatch.value &&
          t != null &&
          t.hasCampaignTarget &&
          (t.targetQty ?? 0) > 0;
    });
    productTotalTargetQty = computed<int>(
      () => activeProductTarget.value?.targetQty ?? 0,
    );
    productTotalCompletedQty = computed<int>(
      () => activeProductTarget.value?.completedQty ?? 0,
    );
    productTotalRemainingQty = computed<int>(
      () => activeProductTarget.value?.remainingQty ?? 0,
    );
    productTotalProgress = computed<double>(
      () => activeProductTarget.value?.progressFraction ?? 0.0,
    );
    productTotalPercent = computed<int>(
      () => activeProductTarget.value?.progressPercent ?? 0,
    );
    isProductTotalTargetReached = computed<bool>(
      () => hasProductTotalTarget.value && productTotalRemainingQty.value <= 0,
    );

    // Meta do dia por produto (usada exclusivamente para disparar o Parabéns)
    dailyTargetEggs = signal<int>(_repository.currentActiveTargetEggs);
    hasDailyTarget = computed<bool>(
      () => hasActiveBatch.value && dailyTargetEggs.value > 0,
    );
    dailyTargetProgress = computed<double>(() {
      final target = dailyTargetEggs.value;
      if (target <= 0) return 0.0;
      return (activeProductTodayNetCount.value / target).clamp(0.0, 1.0);
    });
    dailyTargetPercent = computed<int>(() {
      final target = dailyTargetEggs.value;
      if (target <= 0) return 0;
      return ((activeProductTodayNetCount.value * 100) / target).round().clamp(
        0,
        999,
      );
    });
    isDailyTargetReached = computed<bool>(() {
      final target = dailyTargetEggs.value;
      return hasActiveBatch.value &&
          target > 0 &&
          activeProductTodayNetCount.value >= target;
    });
    isCelebratingGoal = signal<bool>(false);
    isCelebratingCampaignTotal = signal<bool>(false);
    if (isDailyTargetReached.value) {
      _celebratedGoalKeys.add(_currentDailyGoalCelebrationKey());
    }
    if (isProductTotalTargetReached.value) {
      _celebratedGoalKeys.add(_currentCampaignGoalCelebrationKey());
    }

    // Contagem bruta e contagem efetiva líquida do lote ativo
    batchManualAdditions = signal<int>(0);
    batchNetAdjustment = signal<int>(0);
    activeBatchNetCount = signal<int>(_repository.currentActiveBatchNetCount);
    carryOverUnits = signal<int>(_repository.currentActiveCarryOverUnits);
    hasCarryOver = computed<bool>(() {
      final cap = defaultBoxCapacity.value;
      final carry = carryOverUnits.value;
      return cap > 0 && carry > 0 && carry < cap;
    });
    firstBoxTargetCapacity = computed<int>(() {
      final cap = defaultBoxCapacity.value > 0 ? defaultBoxCapacity.value : 50;
      final carry = carryOverUnits.value;
      if (carry > 0 && carry < cap) {
        return cap - carry;
      }
      return cap;
    });
    batchGrossCount = computed<int>(
      () =>
          (activeBatch.value?.producedQuantity ?? 0) +
          batchManualAdditions.value,
    );
    batchEffectiveCount = computed<int>(() => activeBatchNetCount.value);

    // Indica se ainda estamos completando a 1ª caixa que veio aberta do lote anterior
    // (ex: tinha 32 na caixa anterior -> faltam 18 -> enquanto activeBatchNetCount < 18, mostra 0 / 18 .. 17 / 18)
    isCompletingCarryOverBox = computed<bool>(() {
      final capacity = defaultBoxCapacity.value;
      final carry = carryOverUnits.value;
      if (capacity <= 0 || carry <= 0 || carry >= capacity) return false;
      final remainingForFirstBox = capacity - carry;
      return activeBatchNetCount.value < remainingForFirstBox;
    });

    // Capacidade alvo exibida na caixa atual:
    // - Na 1ª caixa continuada: (capacidade - carryOver), ex: 50 - 32 = 18 (exibe "0 / 18")
    // - Nas demais caixas (ou sem sobra): capacidade normal (exibe "0 / 50")
    currentBoxTargetCapacity = computed<int>(() {
      final capacity = defaultBoxCapacity.value;
      if (capacity <= 0) return 50;
      if (isCompletingCarryOverBox.value) {
        return capacity - carryOverUnits.value;
      }
      return capacity;
    });

    // Ovos colocados no lote atual na caixa em aberto:
    // - Enquanto completa a 1ª caixa continuada (batchNet < 18): mostra de 0 até 17 (sobre "/ 18")
    // - Após fechar a 1ª caixa (batchNet >= 18): mostra (batchNet + 32) % 50 (0 até 49 sobre "/ 50")
    currentBoxCount = computed<int>(() {
      final capacity = defaultBoxCapacity.value;
      if (capacity <= 0) return 0;
      final net = activeBatchNetCount.value;
      if (isCompletingCarryOverBox.value) {
        return net;
      }
      final carry = carryOverUnits.value.clamp(0, capacity - 1);
      return (net + carry) % capacity;
    });

    // Progresso percentual da caixa atual (0.0 a 1.0)
    boxProgress = computed<double>(() {
      final targetCap = currentBoxTargetCapacity.value;
      if (targetCap <= 0) return 0.0;
      return (currentBoxCount.value / targetCap).clamp(0.0, 1.0);
    });

    // Caixas fechadas deste lote = inteiro da divisão de (Líquido do Lote + Sobra da Caixa Anterior) pela capacidade
    batchCompletedBoxes = computed<int>(() {
      final capacity = defaultBoxCapacity.value;
      if (capacity <= 0) return 0;
      final carry = carryOverUnits.value.clamp(0, capacity - 1);
      return (activeBatchNetCount.value + carry) ~/ capacity;
    });
    _lastCompletedBoxes = batchCompletedBoxes.value;

    // Alertas e telemetria
    isConveyorRunningWithoutBatch = signal<bool>(false);
    isHitAnimating = signal<bool>(false);
    lastHitAt = signal<DateTime?>(null);
    lastHitSecondsAgo = signal<int>(0);
    lastHitDelta = signal<int>(1);
    lastHitTransitionLabel = signal<String?>(null);
    isRapidPulseWarning = signal<bool>(false);
    rapidPulseWarningText = signal<String?>(null);
    isRecentHitHighlight = computed<bool>(
      () => lastHitAt.value != null && lastHitSecondsAgo.value <= 5,
    );
    lastHitConfirmationText = computed<String?>(() {
      final hitAt = lastHitAt.value;
      final transition = lastHitTransitionLabel.value;
      if (hitAt == null || transition == null || !hasActiveBatch.value) {
        return null;
      }
      final rapidWarn = rapidPulseWarningText.value;
      if (isRapidPulseWarning.value && rapidWarn != null) {
        return rapidWarn;
      }
      final secs = lastHitSecondsAgo.value;
      final delta = lastHitDelta.value;
      if (secs <= 1) {
        return '✓ +$delta CONTADO • AGORA ($transition)';
      }
      if (secs <= 5) {
        return '✓ +$delta CONTADO • há ${secs}s ($transition)';
      }
      if (secs < 60) {
        return 'Último: há ${secs}s ($transition)';
      }
      final mins = secs ~/ 60;
      return 'Último: há ${mins}m ($transition)';
    });
    eggsPerMinute = signal<double>(0.0);
    roomTelemetry = signal<RoomRawData?>(_repository.currentRoom);
    roomSummaryText = signal<String>(_formatRoom(_repository.currentRoom));
    isRoomClimateAlert = signal<bool>(
      _isRoomOutOfRange(_repository.currentRoom),
    );
  }

  static bool _isRoomOutOfRange(RoomRawData? room) =>
      room != null && (room.temp >= 25.0 || room.humidity >= 68.0);

  static String _formatRoom(RoomRawData? room) => room != null
      ? 'Sala: ${room.temp.toStringAsFixed(1)} °C • ${room.humidity.toStringAsFixed(0)}% UR'
      : 'Sala: --.- °C • --% UR';

  String _currentDailyGoalCelebrationKey() {
    final prodId = activeBatch.value?.product.id ?? 'no_prod';
    final orderId = activeProductionOrder.value?.id ?? prodId;
    final target = dailyTargetEggs.value;
    return 'daily_${orderId}_$target';
  }

  String _currentCampaignGoalCelebrationKey() {
    final prodId = activeBatch.value?.product.id ?? 'no_prod';
    final planId = activeProductTarget.value?.campaignPlanId ?? 'no_plan';
    final total = productTotalTargetQty.value;
    return 'campaign_${planId}_${prodId}_$total';
  }

  void _checkGoalCelebration({
    required int previousProductNet,
    required int currentProductNet,
  }) {
    if (!hasActiveBatch.value || currentProductNet <= previousProductNet) {
      return;
    }

    // 1. Verifica atingimento da Meta do Dia lançada no ERP para este produto
    final dailyTarget = dailyTargetEggs.value;
    if (dailyTarget > 0) {
      final dailyKey = _currentDailyGoalCelebrationKey();
      if (previousProductNet < dailyTarget &&
          currentProductNet >= dailyTarget &&
          !_celebratedGoalKeys.contains(dailyKey)) {
        _celebratedGoalKeys.add(dailyKey);
        final targetModel = activeProductTarget.value;
        // Se a meta total do produto já era apenas a OP do dia (`daily_order`), marca também a chave total
        if (targetModel != null && !targetModel.hasCampaignTarget) {
          _celebratedGoalKeys.add(_currentCampaignGoalCelebrationKey());
        }
        triggerGoalCelebration(isCampaignTotal: false);
        return;
      }
    }

    // 2. Verifica se zerou 100% do total faltante da Campanha deste produto
    final targetModel = activeProductTarget.value;
    if (targetModel != null &&
        targetModel.hasCampaignTarget &&
        (targetModel.targetQty ?? 0) > 0 &&
        (targetModel.remainingQty ?? 1) <= 0) {
      final delta = currentProductNet - previousProductNet;
      final prevRemaining = (targetModel.remainingQty ?? 0) + delta;
      final campKey = _currentCampaignGoalCelebrationKey();
      if (prevRemaining > 0 && !_celebratedGoalKeys.contains(campKey)) {
        _celebratedGoalKeys.add(campKey);
        triggerGoalCelebration(isCampaignTotal: true);
      }
    }
  }

  /// Aciona o modal/overlay festivo de parabéns por meta cumprida (e fecha automaticamente após 7s)
  void triggerGoalCelebration({bool? isCampaignTotal}) {
    if (_isDisposed) return;
    final resolvedCampaignMode =
        isCampaignTotal ??
        (!isDailyTargetReached.value && isProductTotalTargetReached.value);
    batch(() {
      isCelebratingCampaignTotal.value = resolvedCampaignMode;
      isCelebratingGoal.value = true;
    });
    _audioService?.playGoalCompleted();
    _goalCelebrationTimer?.cancel();
    _goalCelebrationTimer = Timer(const Duration(seconds: 7), () {
      if (!_isDisposed) {
        isCelebratingGoal.value = false;
      }
    });
  }

  /// Fecha manualmente o modal/overlay de celebração da meta
  void dismissGoalCelebration() {
    _goalCelebrationTimer?.cancel();
    if (!_isDisposed && isCelebratingGoal.value) {
      isCelebratingGoal.value = false;
    }
  }

  void _bindRepositoryStreams() {
    // 1. Acompanhamento reativo do lote ativo e da Ordem de Produção (OP)
    _activeBatchSub = _repository.activeBatchStream.listen((batch) {
      activeBatch.value = batch;
      if (batch != null) {
        defaultBoxCapacity.value = batch.product.defaultBoxCapacity;
        final currentBoxes = batchCompletedBoxes.value;
        if (currentBoxes > _lastCompletedBoxes) {
          _audioService?.playBoxCompleted();
        }
        _lastCompletedBoxes = currentBoxes;
      } else {
        _lastCompletedBoxes = 0;
        dismissGoalCelebration();
      }
    });

    _activeOrderSub = _repository.activeProductionOrderStream.listen((order) {
      activeProductionOrder.value = order;
    });

    _targetEggsSub = _repository.activeTargetEggsStream.listen((target) {
      dailyTargetEggs.value = target;
      if (target > 0 && activeProductTodayNetCount.value >= target) {
        // Se a OP já veio com meta atingida na abertura/restauração, marca como já celebrada
        _celebratedGoalKeys.add(_currentDailyGoalCelebrationKey());
      }
    });

    _availableOrdersSub = _repository.availableProductionOrdersStream.listen((
      orders,
    ) {
      availableProductionOrders.value = orders;
    });

    _productionTargetsSub = _repository.productionTargetsByProductStream.listen(
      (targetsMap) {
        productionTargetsByProduct.value = targetsMap;
        if (isProductTotalTargetReached.value &&
            activeProductTodayNetCount.value == 0) {
          _celebratedGoalKeys.add(_currentCampaignGoalCelebrationKey());
        }
      },
    );

    // 2. Eventos de pulso em tempo real (0ms latência)
    _hitEventSub = _repository.hitEventStream.listen((event) {
      final now = DateTime.now();
      _recentHitTimestamps.add(now);
      _cleanupOldHits(now);
      eggsPerMinute.value = _calculateSpeed(now);

      _audioService?.playEggHit();

      _recordVisualHitConfirmation(delta: event.delta, now: now);
    });

    // 3. Alerta de esteira rodando sem lote aberto
    _conveyorAlertSub = _repository.conveyorWithoutBatchStream.listen((alert) {
      isConveyorRunningWithoutBatch.value = alert;
      if (alert) {
        _audioService?.playConveyorAlert();
      }
    });

    // 4. Contabilidade diária consolidada (0ms Hot Path + Warm Reconcile)
    _dailyAccountingSub = _repository.dailyAccountingStream.listen(
      _updateDailyAccounting,
    );

    // 5. Catálogo de produtos do Supabase e telemetria da sala
    _productsSub = _repository.availableProductsStream.listen((products) {
      availableProducts.value = products;
    });
    _productsLoadingSub = _repository.isSyncingProductsStream.listen((loading) {
      isSyncingProducts.value = loading;
    });
    _productsErrorSub = _repository.productsSyncErrorStream.listen((err) {
      productsSyncError.value = err;
    });

    _roomSub = _repository.roomStream.listen((room) {
      roomTelemetry.value = room;
      final formatted = _formatRoom(room);
      if (roomSummaryText.value != formatted) {
        roomSummaryText.value = formatted;
      }
      final alert = _isRoomOutOfRange(room);
      if (isRoomClimateAlert.value != alert) {
        isRoomClimateAlert.value = alert;
      }
    });

    _carryOverSub = _repository.activeCarryOverUnitsStream.listen((carry) {
      carryOverUnits.value = carry;
    });

    _activeBatchNetSub = _repository.activeBatchNetCountStream.listen((net) {
      activeBatchNetCount.value = net;
    });
  }

  void _updateDailyAccounting(DailyProductionAccountingModel accounting) {
    final activeProdId = activeBatch.value?.product.id;
    final prevProdNet = activeProdId != null
        ? (dailyNetByProduct.value[activeProdId] ?? 0)
        : 0;
    batch(() {
      if (dailyGrossCount.value != accounting.grossCount) {
        dailyGrossCount.value = accounting.grossCount;
      }
      if (dailyDiscardsCount.value != accounting.discardsCount) {
        dailyDiscardsCount.value = accounting.discardsCount;
      }
      if (dailyNetCount.value != accounting.netCount) {
        dailyNetCount.value = accounting.netCount;
      }
      if (dailyCompletedBoxes.value != accounting.completedBoxes) {
        dailyCompletedBoxes.value = accounting.completedBoxes;
      }
      dailyNetByProduct.value = accounting.netByProductId;
      dailyCompletedBoxesByProduct.value =
          accounting.completedBoxesByProductId;
      productionTargetsByProduct.value =
          _repository.currentProductionTargetsByProduct;
    });
    final nextProdNet = activeProdId != null
        ? accounting.netForProduct(activeProdId)
        : 0;
    _checkGoalCelebration(
      previousProductNet: prevProdNet,
      currentProductNet: nextProdNet,
    );
  }

  int _boxDisplayCountForNet(int netValue, int cap, int carry) {
    final safeCarry = carry.clamp(0, cap - 1);
    if (safeCarry > 0) {
      final remFirst = cap - safeCarry;
      if (netValue < remFirst) {
        return netValue;
      }
      if (netValue == remFirst) {
        return remFirst;
      }
    }
    final mod = (netValue + safeCarry) % cap;
    return (netValue > 0 && mod == 0) ? cap : mod;
  }

  void _recordVisualHitConfirmation({
    required int delta,
    required DateTime now,
    bool isManualAdjustment = false,
  }) {
    final safeDelta = max(1, delta);
    final cap = defaultBoxCapacity.value > 0 ? defaultBoxCapacity.value : 50;
    final carry = carryOverUnits.value.clamp(0, cap - 1);
    final afterNet = activeBatchNetCount.value;
    final beforeNet = max(0, afterNet - safeDelta);
    final beforeBox = (carry > 0 && beforeNet < (cap - carry))
        ? beforeNet
        : ((beforeNet + carry) % cap);
    final afterBox = _boxDisplayCountForNet(afterNet, cap, carry);
    final transition = '$beforeBox → $afterBox';

    final prevHitAt = lastHitAt.value;
    final intervalMs = prevHitAt != null
        ? now.difference(prevHitAt).inMilliseconds
        : 999999;

    // Detecta pulso rápido (< 2.2s entre dois ovos na esteira ou salto > 1 de hardware):
    // avisa visualmente o operador para conferir se foram 2 operadores ou repique do sensor.
    final isRapid =
        !isManualAdjustment && (intervalMs <= 2200 || safeDelta > 1);

    batch(() {
      lastHitDelta.value = safeDelta;
      lastHitTransitionLabel.value = transition;
      lastHitSecondsAgo.value = 0;
      lastHitAt.value = now;
      isHitAnimating.value = true;

      if (isRapid) {
        final secsSpan = max(0, (intervalMs / 1000).round());
        final qtyInBurst = safeDelta > 1 ? safeDelta : 2;
        isRapidPulseWarning.value = true;
        rapidPulseWarningText.value =
            '⚡ PULSO RÁPIDO (+$qtyInBurst em ${secsSpan}s • $transition) • Confira';
      }
    });

    if (isRapid) {
      _rapidPulseClearTimer?.cancel();
      _rapidPulseClearTimer = Timer(const Duration(seconds: 8), () {
        if (!_isDisposed) {
          isRapidPulseWarning.value = false;
          rapidPulseWarningText.value = null;
        }
      });
    }

    _hitAnimationTimer?.cancel();
    _hitAnimationTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!_isDisposed) {
        isHitAnimating.value = false;
      }
    });
  }

  void _clearVisualHitConfirmation() {
    _hitAnimationTimer?.cancel();
    _rapidPulseClearTimer?.cancel();
    batch(() {
      isHitAnimating.value = false;
      isRapidPulseWarning.value = false;
      rapidPulseWarningText.value = null;
      lastHitAt.value = null;
      lastHitSecondsAgo.value = 0;
      lastHitTransitionLabel.value = null;
    });
  }

  void _startSpeedTicker() {
    _speedTickerTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now();
      final hitAt = lastHitAt.value;
      if (hitAt != null) {
        final elapsedSec = max(0, now.difference(hitAt).inSeconds);
        if (lastHitSecondsAgo.value != elapsedSec) {
          lastHitSecondsAgo.value = elapsedSec;
        }
      }

      if (_recentHitTimestamps.isEmpty) {
        if (eggsPerMinute.value != 0.0) {
          eggsPerMinute.value = 0.0;
        }
        return;
      }
      _cleanupOldHits(now);
      final newSpeed = _calculateSpeed(now);
      if (eggsPerMinute.value != newSpeed) {
        eggsPerMinute.value = newSpeed;
      }
    });
  }

  void _cleanupOldHits(DateTime now) {
    _recentHitTimestamps.removeWhere(
      (time) => now.difference(time).inSeconds > 60,
    );
  }

  double _calculateSpeed(DateTime now) {
    if (_recentHitTimestamps.isEmpty) return 0.0;
    return _recentHitTimestamps.length.toDouble();
  }

  // --- Comandos do Operador ---

  /// Sincroniza sob demanda a lista de produtos, Ordens de Produção e Metas de Campanha do Supabase
  Future<Result<List<ProductModel>>> refreshProducts() {
    unawaited(
      _repository.refreshProductionOrdersFromSupabase(autoStartIfIdle: false),
    );
    unawaited(_repository.refreshProductionTargetsFromSupabase());
    return _repository.refreshProductsFromSupabase();
  }

  /// Sincroniza sob demanda as metas consolidadas da Campanha em Produção (`v_kiosk_campaign_production`)
  Future<Result<Map<String, KioskProductionTargetModel>>>
  refreshProductionTargets() {
    return _repository.refreshProductionTargetsFromSupabase();
  }

  /// Carrega sob demanda o detalhamento completo (`get_kiosk_production_targets`) de um produto específico
  Future<Result<KioskProductionTargetModel?>> fetchProductTargetDetail(
    String productId, {
    String? recipeId,
  }) {
    return _repository.fetchProductTargetDetail(
      productId: productId,
      recipeId: recipeId,
    );
  }

  KioskProductionTargetModel? targetForProduct(String productId) =>
      productionTargetsByProduct.value[productId];

  int todayNetForProduct(String productId) =>
      dailyNetByProduct.value[productId] ?? 0;

  /// Sincroniza sob demanda as Ordens de Produção (OPs) do Supabase
  Future<Result<List<ProductionOrderModel>>> refreshProductionOrders({
    bool autoStartIfIdle = false,
  }) {
    return _repository.refreshProductionOrdersFromSupabase(
      autoStartIfIdle: autoStartIfIdle,
    );
  }

  /// Inicia ou troca a produção do dia a partir de uma Ordem de Produção (OP) do ERP,
  /// definindo seu produto, quantidade planejada (`plannedQty`) como Meta do Dia e aplicando
  /// automaticamente a sobra da caixa anterior do produto quando `carryOverUnits == null`.
  Future<Result<ProductionBatchModel>> startFromProductionOrder(
    ProductionOrderModel order, {
    int? carryOverUnits,
  }) async {
    final result = await _repository.startBatchFromProductionOrder(
      order: order,
      carryOverUnits: carryOverUnits,
    );
    if (result.isOk) {
      final cap = order.product.defaultBoxCapacity > 0
          ? order.product.defaultBoxCapacity
          : 50;
      final resolvedCarry = _repository.currentActiveCarryOverUnits.clamp(
        0,
        cap - 1,
      );
      batch(() {
        batchManualAdditions.value = 0;
        batchNetAdjustment.value = 0;
        activeBatchNetCount.value = _repository.currentActiveBatchNetCount;
        this.carryOverUnits.value = resolvedCarry;
        defaultBoxCapacity.value = order.product.defaultBoxCapacity;
      });
      _lastCompletedBoxes = batchCompletedBoxes.value;
      _clearVisualHitConfirmation();
    }
    return result;
  }

  /// Consulta quantos ovos sobraram na última caixa aberta do lote anterior do mesmo produto
  Future<Result<({int carryOverUnits, String? sourceProductName})>>
  getLastOpenBoxRemainder({
    String? productId,
    int? targetBoxCapacity,
    String? excludeOrderId,
  }) {
    return _repository.getLastOpenBoxRemainder(
      productId: productId,
      targetBoxCapacity: targetBoxCapacity,
      excludeOrderId: excludeOrderId,
    );
  }

  /// Inicia um novo lote de produção com o produto selecionado.
  /// Quando [carryOverUnits] é `null` (padrão), aplica automaticamente a sobra da última caixa aberta do produto.
  Future<Result<ProductionBatchModel>> startBatch(
    ProductModel product, {
    int? carryOverUnits,
  }) async {
    final result = await _repository.startProductionBatch(
      product: product,
      carryOverUnits: carryOverUnits,
    );
    if (result.isOk) {
      final cap = product.defaultBoxCapacity > 0
          ? product.defaultBoxCapacity
          : 50;
      final resolvedCarry = _repository.currentActiveCarryOverUnits.clamp(
        0,
        cap - 1,
      );
      batch(() {
        batchManualAdditions.value = 0;
        batchNetAdjustment.value = 0;
        activeBatchNetCount.value = _repository.currentActiveBatchNetCount;
        this.carryOverUnits.value = resolvedCarry;
        defaultBoxCapacity.value = product.defaultBoxCapacity;
      });
      _lastCompletedBoxes = batchCompletedBoxes.value;
      _clearVisualHitConfirmation();
    }
    return result;
  }

  /// Troca o produto ativo do dia (fecha o lote anterior com a contagem atual e abre
  /// o novo produto imediatamente, aplicando automaticamente a sobra anterior do novo produto)
  Future<Result<ProductionBatchModel>> switchProduct(
    ProductModel newProduct, {
    int? carryOverUnits,
  }) async {
    final result = await _repository.switchActiveBatchProduct(
      newProduct: newProduct,
      carryOverUnits: carryOverUnits,
    );
    if (result.isOk) {
      final cap = newProduct.defaultBoxCapacity > 0
          ? newProduct.defaultBoxCapacity
          : 50;
      final resolvedCarry = _repository.currentActiveCarryOverUnits.clamp(
        0,
        cap - 1,
      );
      batch(() {
        batchManualAdditions.value = 0;
        batchNetAdjustment.value = 0;
        activeBatchNetCount.value = _repository.currentActiveBatchNetCount;
        this.carryOverUnits.value = resolvedCarry;
        defaultBoxCapacity.value = newProduct.defaultBoxCapacity;
      });
      _lastCompletedBoxes = batchCompletedBoxes.value;
      _clearVisualHitConfirmation();
    }
    return result;
  }

  /// Ajusta a sobra da 1ª caixa (`carryOverUnits`) do lote ativo em tempo real e persiste no SQLite
  Future<Result<Unit>> updateCarryOverUnits(int newCarryOverUnits) async {
    final cap = defaultBoxCapacity.value > 0 ? defaultBoxCapacity.value : 50;
    final safeCarry = newCarryOverUnits.clamp(0, cap > 1 ? cap - 1 : 0);
    final res = await _repository.updateActiveBatchCarryOver(safeCarry);
    if (res.isOk) {
      carryOverUnits.value = safeCarry;
      _updateDailyAccounting(_repository.currentDailyAccounting);
      _lastCompletedBoxes = batchCompletedBoxes.value;
    }
    return res;
  }

  /// Define diretamente quantos ovos faltam para fechar a 1ª caixa (ex: 18 -> salva sobra = 50 - 18 = 32; 50 -> volta ao normal)
  Future<Result<Unit>> setFirstBoxTargetEggs(int targetEggsForFirstBox) {
    final cap = defaultBoxCapacity.value > 0 ? defaultBoxCapacity.value : 50;
    if (targetEggsForFirstBox >= cap) {
      return updateCarryOverUnits(0);
    }
    final safeRemaining = targetEggsForFirstBox.clamp(
      1,
      cap > 1 ? cap - 1 : 1,
    );
    return updateCarryOverUnits(cap - safeRemaining);
  }

  /// Remove a sobra da 1ª caixa do lote ativo, voltando a caixa para a capacidade padrão (ex: 0 / 50)
  Future<Result<Unit>> resetFirstBoxToNormal() {
    return updateCarryOverUnits(0);
  }

  /// Finaliza o lote ativo atual
  Future<Result<Unit>> finishActiveBatch() async {
    final current = activeBatch.value;
    if (current == null) return const Result.ok(unit);
    final res = await _repository.closeActiveBatch(batch: current);
    if (res.isOk) {
      batch(() {
        batchManualAdditions.value = 0;
        batchNetAdjustment.value = 0;
        activeBatchNetCount.value = 0;
        carryOverUnits.value = 0;
      });
      _clearVisualHitConfirmation();
    }
    return res;
  }

  /// Registra ajuste (quebra/descarte negativo ou correção manual positiva) no lote ativo
  Future<Result<Unit>> addDiscards({
    required AdjustmentReasonEnum reason,
    required int quantity,
    String? observation,
  }) async {
    final current = activeBatch.value;
    if (current == null) {
      return Result.error(
        BaseException(
          error: 'Nenhum lote ativo para lançar ajuste',
          stackTrace: StackTrace.current,
          tag: 'EggCountViewModel.addDiscards',
        ),
      );
    }

    final absQty = quantity.abs();
    final signedDelta = reason.isAddition ? absQty : -absQty;
    final rawProduced = current.producedQuantity;
    final boxCap = defaultBoxCapacity.value > 0 ? defaultBoxCapacity.value : 50;
    final carry = carryOverUnits.value.clamp(0, boxCap - 1);

    if (reason.isAddition) {
      final prevProdNet = activeProductTodayNetCount.value;
      final prevBatchBoxes = batchCompletedBoxes.value;
      batchManualAdditions.value += absQty;
      batchNetAdjustment.value += absQty;
      final newDailyNet = (dailyNetCount.value + absQty).clamp(0, 99999999);
      final newBatchNet = (activeBatchNetCount.value + absQty).clamp(
        0,
        99999999,
      );
      final newProdNet = (prevProdNet + absQty).clamp(0, 99999999);
      batch(() {
        dailyGrossCount.value += absQty;
        dailyNetCount.value = newDailyNet;
        activeBatchNetCount.value = newBatchNet;
        dailyCompletedBoxes.value =
            max(0, dailyCompletedBoxes.value - prevBatchBoxes) +
            ((newBatchNet + carry) ~/ boxCap);
        dailyNetByProduct.value = {
          ...dailyNetByProduct.value,
          current.product.id: newProdNet,
        };
      });
      _audioService?.playEggHit();
      _recordVisualHitConfirmation(
        delta: absQty,
        now: DateTime.now(),
        isManualAdjustment: true,
      );
      _checkGoalCelebration(
        previousProductNet: prevProdNet,
        currentProductNet: newProdNet,
      );
    } else {
      final prevBatchBoxes = batchCompletedBoxes.value;
      batchNetAdjustment.value = max(
        -rawProduced,
        batchNetAdjustment.value - absQty,
      );
      final newDailyNet = (dailyNetCount.value - absQty).clamp(0, 99999999);
      final newBatchNet = (activeBatchNetCount.value - absQty).clamp(
        0,
        99999999,
      );
      batch(() {
        dailyDiscardsCount.value += absQty;
        dailyNetCount.value = newDailyNet;
        activeBatchNetCount.value = newBatchNet;
        dailyCompletedBoxes.value =
            max(0, dailyCompletedBoxes.value - prevBatchBoxes) +
            ((newBatchNet + carry) ~/ boxCap);
      });
      _audioService?.playEggUndo();
    }
    _lastCompletedBoxes = batchCompletedBoxes.value;

    final res = await _repository.registerAdjustment(
      batchId: current.id,
      deltaQty: signedDelta,
      reason: reason,
      observation: observation,
    );
    activeBatchNetCount.value = _repository.currentActiveBatchNetCount;
    _updateDailyAccounting(_repository.currentDailyAccounting);
    return res;
  }

  /// Atualiza os valores da contabilidade diária
  Future<void> refreshDailyStats() async {
    await _repository.refreshDailyAccounting();
  }

  void dispose() {
    _isDisposed = true;
    _activeBatchSub?.cancel();
    _activeOrderSub?.cancel();
    _targetEggsSub?.cancel();
    _availableOrdersSub?.cancel();
    _hitEventSub?.cancel();
    _conveyorAlertSub?.cancel();
    _dailyAccountingSub?.cancel();
    _productsSub?.cancel();
    _productsLoadingSub?.cancel();
    _productsErrorSub?.cancel();
    _roomSub?.cancel();
    _carryOverSub?.cancel();
    _activeBatchNetSub?.cancel();
    _productionTargetsSub?.cancel();
    _hitAnimationTimer?.cancel();
    _rapidPulseClearTimer?.cancel();
    _speedTickerTimer?.cancel();
    _goalCelebrationTimer?.cancel();
  }
}
