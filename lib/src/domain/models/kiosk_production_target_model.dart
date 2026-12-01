import 'dart:math';

import 'package:gm_fabrica_monitoramento/src/domain/models/production_order_model.dart';

/// Origem individual da demanda de uma receita/produto na campanha ativa
/// (demanda direta ou dependência recursiva para montar cestas/kits).
final class CampaignDemandOriginModel {
  final String label;
  final int quantity;
  final String quantityFormatted;
  final String unitLabel;
  final bool isSubRecipeDependency;
  final String? parentRecipeId;
  final String? parentRecipeName;

  const CampaignDemandOriginModel({
    required this.label,
    required this.quantity,
    required this.quantityFormatted,
    this.unitLabel = 'un',
    this.isSubRecipeDependency = false,
    this.parentRecipeId,
    this.parentRecipeName,
  });

  factory CampaignDemandOriginModel.fromMap(Map<String, dynamic> map) {
    final rawQty = map['quantity'];
    final qtyInt = KioskProductionTargetModel.parseQtyInt(rawQty);
    return CampaignDemandOriginModel(
      label: (map['label'] as String?)?.trim() ?? 'Demanda',
      quantity: qtyInt,
      quantityFormatted: KioskProductionTargetModel.formatQtyRaw(rawQty),
      unitLabel: (map['unit_label'] as String?)?.trim().isNotEmpty == true
          ? (map['unit_label'] as String).trim()
          : 'un',
      isSubRecipeDependency: (map['is_sub_recipe_dependency'] as bool?) ?? false,
      parentRecipeId: map['parent_recipe_id'] as String?,
      parentRecipeName: (map['parent_recipe_name'] as String?)?.trim(),
    );
  }
}

/// Resumo de lote/OP já concluído (`status = 'concluido'`) retornado no JSONB `completed_orders`.
final class KioskCompletedOrderSummaryModel {
  final String id;
  final String? finishedLotCode;
  final int actualQty;
  final int scrapQty;
  final DateTime? plannedStartDate;
  final DateTime? startedAt;
  final DateTime? completedAt;

  const KioskCompletedOrderSummaryModel({
    required this.id,
    this.finishedLotCode,
    required this.actualQty,
    this.scrapQty = 0,
    this.plannedStartDate,
    this.startedAt,
    this.completedAt,
  });

  factory KioskCompletedOrderSummaryModel.fromMap(Map<String, dynamic> map) {
    return KioskCompletedOrderSummaryModel(
      id: (map['id'] as String?) ?? '',
      finishedLotCode: (map['finished_lot_code'] as String?)?.trim(),
      actualQty: KioskProductionTargetModel.parseQtyInt(map['actual_qty']),
      scrapQty: KioskProductionTargetModel.parseQtyInt(map['scrap_qty']),
      plannedStartDate: KioskProductionTargetModel.parseDate(
        map['planned_start_date'],
      ),
      startedAt: KioskProductionTargetModel.parseDate(map['started_at']),
      completedAt: KioskProductionTargetModel.parseDate(map['completed_at']),
    );
  }
}

/// Resumo de OP programada ou em andamento no dia retornado no JSONB `today_orders`.
final class KioskTodayOrderSummaryModel {
  final String id;
  final String status;
  final int plannedQty;
  final int actualQty;
  final int scrapQty;
  final String? finishedLotCode;
  final DateTime? plannedStartDate;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final String? campaignPlanId;

  const KioskTodayOrderSummaryModel({
    required this.id,
    required this.status,
    required this.plannedQty,
    this.actualQty = 0,
    this.scrapQty = 0,
    this.finishedLotCode,
    this.plannedStartDate,
    this.startedAt,
    this.completedAt,
    this.campaignPlanId,
  });

  bool get isCompleted => status == 'concluido';
  bool get isInProgress => status == 'em_processo';

  factory KioskTodayOrderSummaryModel.fromMap(Map<String, dynamic> map) {
    return KioskTodayOrderSummaryModel(
      id: (map['id'] as String?) ?? '',
      status: (map['status'] as String?)?.trim() ?? 'planejado',
      plannedQty: KioskProductionTargetModel.parseQtyInt(map['planned_qty']),
      actualQty: KioskProductionTargetModel.parseQtyInt(map['actual_qty']),
      scrapQty: KioskProductionTargetModel.parseQtyInt(map['scrap_qty']),
      finishedLotCode: (map['finished_lot_code'] as String?)?.trim(),
      plannedStartDate: KioskProductionTargetModel.parseDate(
        map['planned_start_date'],
      ),
      startedAt: KioskProductionTargetModel.parseDate(map['started_at']),
      completedAt: KioskProductionTargetModel.parseDate(map['completed_at']),
      campaignPlanId: map['campaign_plan_id'] as String?,
    );
  }
}

/// Projeção consolidada de `public.v_kiosk_campaign_production` / `public.get_kiosk_production_targets`,
/// enriquecida com reconciliação em tempo real (0ms) dos lotes produzidos hoje no Kiosk.
final class KioskProductionTargetModel {
  final String recipeId;
  final int recipeVersion;
  final bool isDefaultRecipe;
  final String productId;
  final String productName;
  final String labelName;
  final String unitLabel;
  final int unitWeightGrams;
  final int defaultBoxCapacity;
  final String targetSource; // 'campaign' | 'daily_order' | 'none'
  final bool hasTarget;
  final bool hasCampaignTarget;
  final bool hasOpenTodayOrder;
  final String? campaignPlanId;
  final String? campaignName;
  final bool isUsedInOtherProducts;
  final int? targetQty;
  final int? directQty;
  final int? dependencyQty;
  final int? completedQty;
  final int? remainingQty;
  final int? progressPercent;
  final int? remainingBoxesCeil;
  final int? remainingFullBoxes;
  final int? remainingLooseUnits;
  final int todayPlannedQty;
  final int todayCompletedQty;
  final List<CampaignDemandOriginModel> origins;
  final List<KioskCompletedOrderSummaryModel> completedOrders;
  final List<KioskTodayOrderSummaryModel> todayOrders;

  const KioskProductionTargetModel({
    required this.recipeId,
    this.recipeVersion = 1,
    this.isDefaultRecipe = true,
    required this.productId,
    required this.productName,
    required this.labelName,
    this.unitLabel = 'un',
    required this.unitWeightGrams,
    required this.defaultBoxCapacity,
    this.targetSource = 'none',
    this.hasTarget = false,
    this.hasCampaignTarget = false,
    this.hasOpenTodayOrder = false,
    this.campaignPlanId,
    this.campaignName,
    this.isUsedInOtherProducts = false,
    this.targetQty,
    this.directQty,
    this.dependencyQty,
    this.completedQty,
    this.remainingQty,
    this.progressPercent,
    this.remainingBoxesCeil,
    this.remainingFullBoxes,
    this.remainingLooseUnits,
    this.todayPlannedQty = 0,
    this.todayCompletedQty = 0,
    this.origins = const [],
    this.completedOrders = const [],
    this.todayOrders = const [],
  });

  bool get isTargetCompleted =>
      hasTarget &&
      targetQty != null &&
      targetQty! > 0 &&
      (remainingQty ?? 0) <= 0;

  double get progressFraction {
    final total = targetQty;
    final done = completedQty;
    if (total == null || total <= 0 || done == null || done <= 0) return 0.0;
    return (done / total).clamp(0.0, 1.0);
  }

  /// Rótulo amigável de caixas restantes (ex.: "25 cx" ou "24 cx + 40 un").
  String get remainingBoxesShortLabel {
    final rem = remainingQty;
    if (rem == null || rem <= 0) return '0 cx';
    final ceilBoxes =
        remainingBoxesCeil ?? ((rem + defaultBoxCapacity - 1) ~/ defaultBoxCapacity);
    return '$ceilBoxes cx';
  }

  /// Detalhamento completo em caixas fechadas + unidades avulsas.
  String get remainingBoxesDetailedLabel {
    final rem = remainingQty;
    if (rem == null) return 'Sem meta definida';
    if (rem <= 0) return '0 caixas pendentes';
    final cap = defaultBoxCapacity > 0 ? defaultBoxCapacity : 50;
    final full = remainingFullBoxes ?? (rem ~/ cap);
    final loose = remainingLooseUnits ?? (rem % cap);
    if (full > 0 && loose > 0) {
      return '$full cx fechadas + $loose $unitLabel';
    }
    if (full > 0) {
      return '$full ${full == 1 ? 'caixa fechada' : 'caixas fechadas'}';
    }
    return '$loose $unitLabel avulsos (< 1 cx)';
  }

  /// Reconcilia os números do banco (`completed_qty` apenas de OPs `concluido`) com a
  /// produção líquida em andamento hoje no Kiosk (`localTodayNet`), garantindo atualização
  /// em 0ms sem contagem em dobro quando uma OP do dia muda para `concluido`.
  KioskProductionTargetModel withLiveTodayProduction(int localTodayNet) {
    final safeLocalToday = max(0, localTodayNet);
    final openRemoteToday = todayOrders
        .where((o) => !o.isCompleted)
        .fold<int>(0, (sum, o) => sum + o.actualQty);

    final effectiveTodayDone = max(
      safeLocalToday,
      todayCompletedQty + openRemoteToday,
    );

    if (!hasTarget || targetQty == null) {
      return KioskProductionTargetModel(
        recipeId: recipeId,
        recipeVersion: recipeVersion,
        isDefaultRecipe: isDefaultRecipe,
        productId: productId,
        productName: productName,
        labelName: labelName,
        unitLabel: unitLabel,
        unitWeightGrams: unitWeightGrams,
        defaultBoxCapacity: defaultBoxCapacity,
        targetSource: targetSource,
        hasTarget: hasTarget,
        hasCampaignTarget: hasCampaignTarget,
        hasOpenTodayOrder: hasOpenTodayOrder,
        campaignPlanId: campaignPlanId,
        campaignName: campaignName,
        isUsedInOtherProducts: isUsedInOtherProducts,
        targetQty: targetQty,
        directQty: directQty,
        dependencyQty: dependencyQty,
        completedQty: completedQty,
        remainingQty: remainingQty,
        progressPercent: progressPercent,
        remainingBoxesCeil: remainingBoxesCeil,
        remainingFullBoxes: remainingFullBoxes,
        remainingLooseUnits: remainingLooseUnits,
        todayPlannedQty: todayPlannedQty,
        todayCompletedQty: effectiveTodayDone,
        origins: origins,
        completedOrders: completedOrders,
        todayOrders: todayOrders,
      );
    }

    final total = max(0, targetQty!);
    final baseCompleted = max(0, completedQty ?? 0);

    final int completedBeforeToday;
    if (hasCampaignTarget) {
      final campaignCompletedToday = todayOrders
          .where(
            (o) =>
                o.isCompleted &&
                (campaignPlanId == null || o.campaignPlanId == campaignPlanId),
          )
          .fold<int>(0, (sum, o) => sum + o.actualQty);
      completedBeforeToday = max(0, baseCompleted - campaignCompletedToday);
    } else {
      completedBeforeToday = max(0, baseCompleted - todayCompletedQty);
    }

    final liveCompleted = completedBeforeToday + effectiveTodayDone;
    final liveRemaining = max(0, total - liveCompleted);
    final cap = defaultBoxCapacity > 0 ? defaultBoxCapacity : 50;
    final liveBoxesCeil = liveRemaining <= 0
        ? 0
        : ((liveRemaining + cap - 1) ~/ cap);
    final liveFullBoxes = liveRemaining ~/ cap;
    final liveLoose = liveRemaining % cap;
    final livePct = total <= 0
        ? (liveCompleted > 0 ? 100 : 0)
        : min(100, ((liveCompleted * 100) / total).round());

    return KioskProductionTargetModel(
      recipeId: recipeId,
      recipeVersion: recipeVersion,
      isDefaultRecipe: isDefaultRecipe,
      productId: productId,
      productName: productName,
      labelName: labelName,
      unitLabel: unitLabel,
      unitWeightGrams: unitWeightGrams,
      defaultBoxCapacity: cap,
      targetSource: targetSource,
      hasTarget: true,
      hasCampaignTarget: hasCampaignTarget,
      hasOpenTodayOrder: hasOpenTodayOrder,
      campaignPlanId: campaignPlanId,
      campaignName: campaignName,
      isUsedInOtherProducts: isUsedInOtherProducts,
      targetQty: total,
      directQty: directQty,
      dependencyQty: dependencyQty,
      completedQty: liveCompleted,
      remainingQty: liveRemaining,
      progressPercent: livePct,
      remainingBoxesCeil: liveBoxesCeil,
      remainingFullBoxes: liveFullBoxes,
      remainingLooseUnits: liveLoose,
      todayPlannedQty: todayPlannedQty,
      todayCompletedQty: effectiveTodayDone,
      origins: origins,
      completedOrders: completedOrders,
      todayOrders: todayOrders,
    );
  }

  /// Constrói um alvo consolidado de fallback a partir de OPs do dia (`ProductionOrderModel`)
  /// quando a view `v_kiosk_campaign_production` ainda não retornou linha para o produto.
  factory KioskProductionTargetModel.fromDailyOrdersFallback({
    required List<ProductionOrderModel> productOrdersToday,
    int localTodayNet = 0,
  }) {
    final first = productOrdersToday.first;
    final cap = first.product.defaultBoxCapacity > 0
        ? first.product.defaultBoxCapacity
        : 50;
    final totalPlanned = productOrdersToday.fold<int>(
      0,
      (s, o) => s + o.plannedQty,
    );
    final completedToday = productOrdersToday
        .where((o) => o.isCompleted)
        .fold<int>(0, (s, o) => s + o.actualQty);

    final base = KioskProductionTargetModel(
      recipeId: first.recipeId,
      recipeVersion: first.recipeVersion,
      isDefaultRecipe: true,
      productId: first.product.id,
      productName: first.product.name,
      labelName: first.product.name,
      unitLabel: first.product.isEgg ? 'ovos' : 'un',
      unitWeightGrams: first.product.unitWeightGrams,
      defaultBoxCapacity: cap,
      targetSource: 'daily_order',
      hasTarget: totalPlanned > 0,
      hasCampaignTarget: false,
      hasOpenTodayOrder: productOrdersToday.any((o) => !o.isCompleted),
      targetQty: totalPlanned,
      directQty: totalPlanned,
      dependencyQty: 0,
      completedQty: completedToday,
      remainingQty: max(0, totalPlanned - completedToday),
      progressPercent: totalPlanned > 0
          ? min(100, ((completedToday * 100) / totalPlanned).round())
          : 0,
      remainingBoxesCeil: totalPlanned > 0
          ? ((max(0, totalPlanned - completedToday) + cap - 1) ~/ cap)
          : 0,
      remainingFullBoxes: max(0, totalPlanned - completedToday) ~/ cap,
      remainingLooseUnits: max(0, totalPlanned - completedToday) % cap,
      todayPlannedQty: totalPlanned,
      todayCompletedQty: completedToday,
      origins: [
        CampaignDemandOriginModel(
          label: 'OPs programadas no dia',
          quantity: totalPlanned,
          quantityFormatted: '$totalPlanned',
          unitLabel: first.product.isEgg ? 'ovos' : 'un',
        ),
      ],
      todayOrders: [
        for (final o in productOrdersToday)
          KioskTodayOrderSummaryModel(
            id: o.id,
            status: o.status,
            plannedQty: o.plannedQty,
            actualQty: o.actualQty,
            scrapQty: o.scrapQty,
            finishedLotCode: o.finishedLotCode,
            plannedStartDate: o.plannedStartDate,
            startedAt: o.startedAt,
            completedAt: o.completedAt,
          ),
      ],
    );

    return base.withLiveTodayProduction(localTodayNet);
  }

  factory KioskProductionTargetModel.fromSupabaseMap(Map<String, dynamic> map) {
    final rawBoxCap = parseQtyInt(map['default_box_capacity'], fallback: 50);
    final boxCap = rawBoxCap > 0 ? rawBoxCap : 50;
    final hasTarget = (map['has_target'] as bool?) ?? false;

    final rawOrigins = map['origins'];
    final originsList = <CampaignDemandOriginModel>[
      if (rawOrigins is List)
        for (final item in rawOrigins)
          if (item is Map)
            CampaignDemandOriginModel.fromMap(Map<String, dynamic>.from(item)),
    ];

    final rawCompleted = map['completed_orders'];
    final completedList = <KioskCompletedOrderSummaryModel>[
      if (rawCompleted is List)
        for (final item in rawCompleted)
          if (item is Map)
            KioskCompletedOrderSummaryModel.fromMap(
              Map<String, dynamic>.from(item),
            ),
    ];

    final rawToday = map['today_orders'];
    final todayList = <KioskTodayOrderSummaryModel>[
      if (rawToday is List)
        for (final item in rawToday)
          if (item is Map)
            KioskTodayOrderSummaryModel.fromMap(
              Map<String, dynamic>.from(item),
            ),
    ];

    return KioskProductionTargetModel(
      recipeId: (map['recipe_id'] as String?) ?? '',
      recipeVersion: parseQtyInt(map['recipe_version'], fallback: 1),
      isDefaultRecipe: (map['is_default_recipe'] as bool?) ?? true,
      productId: (map['product_id'] as String?) ?? '',
      productName: (map['product_name'] as String?)?.trim() ?? 'Produto',
      labelName: (map['label_name'] as String?)?.trim() ?? 'Produto',
      unitLabel: (map['unit_label'] as String?)?.trim().isNotEmpty == true
          ? (map['unit_label'] as String).trim()
          : 'un',
      unitWeightGrams: parseQtyInt(map['unit_weight_grams'], fallback: 250),
      defaultBoxCapacity: boxCap,
      targetSource: (map['target_source'] as String?)?.trim() ?? 'none',
      hasTarget: hasTarget,
      hasCampaignTarget: (map['has_campaign_target'] as bool?) ?? false,
      hasOpenTodayOrder: (map['has_open_today_order'] as bool?) ?? false,
      campaignPlanId: map['campaign_plan_id'] as String?,
      campaignName: (map['campaign_name'] as String?)?.trim(),
      isUsedInOtherProducts:
          (map['is_used_in_other_products'] as bool?) ?? false,
      targetQty: map['target_qty'] != null ? parseQtyInt(map['target_qty']) : null,
      directQty: map['direct_qty'] != null ? parseQtyInt(map['direct_qty']) : null,
      dependencyQty: map['dependency_qty'] != null
          ? parseQtyInt(map['dependency_qty'])
          : null,
      completedQty: map['completed_qty'] != null
          ? parseQtyInt(map['completed_qty'])
          : null,
      remainingQty: map['remaining_qty'] != null
          ? parseQtyInt(map['remaining_qty'])
          : null,
      progressPercent: map['progress_pct'] != null
          ? parseQtyInt(map['progress_pct'])
          : null,
      remainingBoxesCeil: map['remaining_boxes_ceil'] != null
          ? parseQtyInt(map['remaining_boxes_ceil'])
          : null,
      remainingFullBoxes: map['remaining_full_boxes'] != null
          ? parseQtyInt(map['remaining_full_boxes'])
          : null,
      remainingLooseUnits: map['remaining_loose_units'] != null
          ? parseQtyInt(map['remaining_loose_units'])
          : null,
      todayPlannedQty: parseQtyInt(map['today_planned_qty']),
      todayCompletedQty: parseQtyInt(map['today_completed_qty']),
      origins: originsList,
      completedOrders: completedList,
      todayOrders: todayList,
    );
  }

  static int parseQtyInt(Object? raw, {int fallback = 0}) {
    if (raw == null) return fallback;
    if (raw is int) return raw;
    if (raw is num) return raw.round();
    if (raw is String) {
      final normalized = raw.trim().replaceAll(',', '.');
      final asInt = int.tryParse(normalized);
      if (asInt != null) return asInt;
      final asNum = num.tryParse(normalized);
      if (asNum != null) return asNum.round();
    }
    return fallback;
  }

  static String formatQtyRaw(Object? raw) {
    if (raw == null) return '0';
    if (raw is int) return '$raw';
    if (raw is num) {
      if (raw == raw.truncateToDouble()) return '${raw.toInt()}';
      return raw.toStringAsFixed(2).replaceAll('.', ',');
    }
    if (raw is String) {
      final trimmed = raw.trim();
      final parsed = num.tryParse(trimmed.replaceAll(',', '.'));
      if (parsed != null) {
        if (parsed == parsed.truncateToDouble()) return '${parsed.toInt()}';
        return parsed.toStringAsFixed(2).replaceAll('.', ',');
      }
      return trimmed;
    }
    return '$raw';
  }

  static DateTime? parseDate(Object? raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw;
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim());
    }
    return null;
  }
}
