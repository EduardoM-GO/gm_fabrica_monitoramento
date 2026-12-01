import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gm_fabrica_monitoramento/src/core/supabase/supabase_bootstrap.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/freezer_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/kiosk_production_target_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/product_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/production_order_model.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Contrato de busca e sincronização de Produtos (`public.products`),
/// Ordens de Produção (`public.production_orders`), Metas de Campanha
/// (`public.v_kiosk_campaign_production` / `public.get_kiosk_production_targets`)
/// e Equipamentos (`public.cost_centers` + `public.freezer_sensor_bindings`) no Supabase.
abstract interface class CatalogRemoteDatasource {
  bool get isAuthenticated;
  String? get currentUserEmail;

  Future<List<ProductModel>> fetchActiveProducts();
  Future<List<ProductionOrderModel>> fetchActiveProductionOrders();
  Future<List<KioskProductionTargetModel>> fetchKioskProductionTargets({
    String? linkedCampaignPlanId,
  });
  Future<KioskProductionTargetModel?> fetchProductProductionTarget({
    required String productId,
    String? recipeId,
    String? linkedCampaignPlanId,
  });
  Future<ProductionOrderModel?> fetchLatestPreviousOrderWithProduction({
    required String productId,
    String? excludeOrderId,
  });
  Future<void> updateProductionOrderProgress({
    required String orderId,
    required int actualQty,
    required int scrapQty,
    bool markInProgress = false,
  });
  Future<List<EquipmentModel>> fetchEquipments();
  Future<List<FreezerSensorBindingModel>> fetchFreezerSensorBindings();

  Future<void> upsertFreezerSensorBinding(FreezerSensorBindingModel binding);

  void subscribeRealtime({
    VoidCallback? onProductsChanged,
    VoidCallback? onProductionOrdersChanged,
    VoidCallback? onCampaignTargetsChanged,
    VoidCallback? onEquipmentsChanged,
    VoidCallback? onBindingsChanged,
  });

  void dispose();
}

/// Implementação real conectada ao Supabase do ERP (`gm_chocolates_sistema`).
final class SupabaseCatalogDatasource implements CatalogRemoteDatasource {
  final SupabaseClient? _injectedClient;
  RealtimeChannel? _channel;

  SupabaseCatalogDatasource({SupabaseClient? client})
    : _injectedClient = client;

  SupabaseClient? get _client => _injectedClient ?? supabaseOrNull;

  @override
  bool get isAuthenticated => _client?.auth.currentSession != null;

  @override
  String? get currentUserEmail => _client?.auth.currentUser?.email;

  @override
  Future<List<ProductModel>> fetchActiveProducts() async {
    final client = _client;
    if (client == null) return const [];

    final rows = await client
        .from('products')
        .select()
        .eq('is_active', true)
        .order('name');

    return [
      for (final row in rows as List)
        ProductModel.fromSupabaseMap(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  Future<List<ProductionOrderModel>> fetchActiveProductionOrders() async {
    final client = _client;
    if (client == null) return const [];

    try {
      final rows = await client
          .from('production_orders')
          .select('*, recipes(id, name, version, products(*))')
          .inFilter('status', ['em_processo', 'planejado'])
          .order('planned_start_date', ascending: true)
          .order('created_at', ascending: false);

      final orders = <ProductionOrderModel>[];
      for (final row in rows as List) {
        final parsed = ProductionOrderModel.tryFromSupabaseMap(
          Map<String, dynamic>.from(row as Map),
        );
        if (parsed != null) {
          orders.add(parsed);
        }
      }

      // Prioriza OPs 'em_processo' seguidas das agendadas para hoje
      final now = DateTime.now();
      orders.sort((a, b) {
        if (a.isInProgress != b.isInProgress) {
          return a.isInProgress ? -1 : 1;
        }
        final aToday = a.isScheduledForDate(now);
        final bToday = b.isScheduledForDate(now);
        if (aToday != bToday) {
          return aToday ? -1 : 1;
        }
        return 0;
      });

      return orders;
    } catch (e) {
      debugPrint('Aviso ao buscar production_orders no Supabase: $e');
      return const [];
    }
  }

  @override
  Future<List<KioskProductionTargetModel>> fetchKioskProductionTargets({
    String? linkedCampaignPlanId,
  }) async {
    final client = _client;
    if (client == null) return const [];

    final normalizedLinkedPlanId = linkedCampaignPlanId?.trim();
    final hasExplicitLinkedPlan =
        normalizedLinkedPlanId != null && normalizedLinkedPlanId.isNotEmpty;

    List<KioskProductionTargetModel> viewTargets = const [];
    try {
      final rows = await client.from('v_kiosk_campaign_production').select();
      viewTargets = [
        for (final row in rows as List)
          if (row is Map)
            KioskProductionTargetModel.fromSupabaseMap(
              Map<String, dynamic>.from(row),
            ),
      ];
    } catch (e) {
      debugPrint(
        'Aviso ao buscar v_kiosk_campaign_production no Supabase: $e',
      );
    }

    final viewCampaignTargets = viewTargets
        .where((t) => t.hasCampaignTarget)
        .toList();
    final viewCampaignPlanId = viewCampaignTargets.isNotEmpty
        ? viewCampaignTargets.first.campaignPlanId
        : null;

    // 1. Se a OP ativa está vinculada a uma campanha específica (`campaign_plan_id`),
    //    sempre prioriza essa campanha (mesmo que `is_in_production` esteja false ou seja outra campanha).
    if (hasExplicitLinkedPlan) {
      if (viewCampaignPlanId == normalizedLinkedPlanId &&
          viewCampaignTargets.isNotEmpty) {
        return viewCampaignTargets;
      }
      final linkedPlanTargets = await _fetchCampaignTargetsForPlan(
        client,
        planId: normalizedLinkedPlanId,
      );
      if (linkedPlanTargets.isNotEmpty) {
        return linkedPlanTargets;
      }
    }

    // 2. Se a view retornou uma campanha ativa (`is_in_production = true`), utiliza ela.
    if (viewCampaignTargets.isNotEmpty) {
      return viewCampaignTargets;
    }

    // 3. Fallback: se nenhuma campanha estava marcada com `is_in_production = true`,
    //    descobre a campanha vinculada à OP mais recente em `production_orders.campaign_plan_id`.
    final inferredPlanId = await _inferLinkedCampaignPlanIdFromOrders(client);
    if (inferredPlanId != null && inferredPlanId.isNotEmpty) {
      final inferredTargets = await _fetchCampaignTargetsForPlan(
        client,
        planId: inferredPlanId,
      );
      if (inferredTargets.isNotEmpty) {
        return inferredTargets;
      }
    }

    return const [];
  }

  @override
  Future<KioskProductionTargetModel?> fetchProductProductionTarget({
    required String productId,
    String? recipeId,
    String? linkedCampaignPlanId,
  }) async {
    final client = _client;
    if (client == null || productId.trim().isEmpty) return null;

    final normalizedLinkedPlanId = linkedCampaignPlanId?.trim();
    final hasExplicitLinkedPlan =
        normalizedLinkedPlanId != null && normalizedLinkedPlanId.isNotEmpty;

    KioskProductionTargetModel? rpcTarget;
    try {
      final rows = await client.rpc(
        'get_kiosk_production_targets',
        params: {
          'p_product_id': productId,
          if (recipeId != null && recipeId.trim().isNotEmpty)
            'p_recipe_id': recipeId,
        },
      );
      if (rows is List && rows.isNotEmpty && rows.first is Map) {
        rpcTarget = KioskProductionTargetModel.fromSupabaseMap(
          Map<String, dynamic>.from(rows.first as Map),
        );
      }
    } catch (e) {
      debugPrint(
        'Aviso ao consultar get_kiosk_production_targets ($productId): $e',
      );
    }

    // Se a RPC já retornou a meta da campanha correta, devolve diretamente
    if (rpcTarget != null &&
        rpcTarget.hasCampaignTarget &&
        (!hasExplicitLinkedPlan ||
            rpcTarget.campaignPlanId == normalizedLinkedPlanId)) {
      return rpcTarget;
    }

    // Caso contrário, resolve pela campanha vinculada à OP (ou inferida de production_orders)
    final planIdToResolve = hasExplicitLinkedPlan
        ? normalizedLinkedPlanId
        : await _inferLinkedCampaignPlanIdFromOrders(
            client,
            productId: productId,
          );
    if (planIdToResolve != null && planIdToResolve.isNotEmpty) {
      final planTargets = await _fetchCampaignTargetsForPlan(
        client,
        planId: planIdToResolve,
      );
      final match = planTargets
          .where(
            (t) =>
                t.productId == productId &&
                (recipeId == null ||
                    recipeId.trim().isEmpty ||
                    t.recipeId == recipeId),
          )
          .firstOrNull;
      if (match != null) {
        return match;
      }
    }

    return rpcTarget;
  }

  Future<String?> _inferLinkedCampaignPlanIdFromOrders(
    SupabaseClient client, {
    String? productId,
  }) async {
    try {
      final rows = await client
          .from('production_orders')
          .select('campaign_plan_id, status, recipes(product_id)')
          .not('campaign_plan_id', 'is', null)
          .order('started_at', ascending: false)
          .order('created_at', ascending: false)
          .limit(30);

      String? firstAny;
      String? firstInProgress;
      for (final raw in rows as List) {
        if (raw is! Map) continue;
        final planId = (raw['campaign_plan_id'] as String?)?.trim();
        if (planId == null || planId.isEmpty) continue;
        final status = (raw['status'] as String?)?.trim();
        final rawRecipe = raw['recipes'];
        final rowProdId = rawRecipe is Map
            ? (rawRecipe['product_id'] as String?)?.trim()
            : null;

        if (productId != null &&
            productId.isNotEmpty &&
            rowProdId == productId) {
          return planId;
        }
        firstAny ??= planId;
        if (firstInProgress == null &&
            (status == 'em_processo' || status == 'planejado')) {
          firstInProgress = planId;
        }
      }
      return firstInProgress ?? firstAny;
    } catch (e) {
      debugPrint('Aviso ao inferir campaign_plan_id em production_orders: $e');
      return null;
    }
  }

  /// Constrói a visão consolidada completa da campanha para um `campaign_plan_id` específico
  /// (usando `expand_campaign_recipe_demands` ou fallback direto nas tabelas de explosão)
  /// somando todas as OPs `concluido` vinculadas àquela campanha.
  Future<List<KioskProductionTargetModel>> _fetchCampaignTargetsForPlan(
    SupabaseClient client, {
    required String planId,
  }) async {
    try {
      final planRow = await client
          .from('material_explosion_plans')
          .select('id, name, is_active')
          .eq('id', planId)
          .maybeSingle();
      if (planRow == null) return const [];
      final planName =
          (planRow['name'] as String?)?.trim().isNotEmpty == true
          ? (planRow['name'] as String).trim()
          : 'Campanha';

      // 1. Tenta explodir demandas via RPC `expand_campaign_recipe_demands`
      List<Map<String, dynamic>> expandedRows = const [];
      try {
        final rpcRes = await client.rpc(
          'expand_campaign_recipe_demands',
          params: {'p_plan_id': planId},
        );
        if (rpcRes is List) {
          expandedRows = [
            for (final item in rpcRes)
              if (item is Map) Map<String, dynamic>.from(item),
          ];
        }
      } catch (e) {
        debugPrint(
          'Fallback local de explosão de campanha ($planId) sem RPC: $e',
        );
        expandedRows = await _expandCampaignDemandsLocally(client, planId);
      }

      if (expandedRows.isEmpty) return const [];

      final recipeIds = {
        for (final row in expandedRows)
          if ((row['recipe_id'] as String?)?.isNotEmpty == true)
            row['recipe_id'] as String,
      }.toList();
      if (recipeIds.isEmpty) return const [];

      // 2. Busca metadados de receitas e produtos
      final recipeRows = await client
          .from('recipes')
          .select('id, name, version, is_default, yield_unit, products(*)')
          .inFilter('id', recipeIds);

      final recipeMapById = <String, Map<String, dynamic>>{};
      for (final raw in recipeRows as List) {
        if (raw is Map) {
          final m = Map<String, dynamic>.from(raw);
          final id = m['id'] as String?;
          if (id != null && id.isNotEmpty) {
            recipeMapById[id] = m;
          }
        }
      }

      // 3. Busca TODAS as OPs vinculadas a esta campanha (histórico completo + hoje)
      final orderRows = await client
          .from('production_orders')
          .select(
            'id, recipe_id, status, planned_qty, actual_qty, scrap_qty, '
            'finished_lot_code, planned_start_date, started_at, completed_at, '
            'created_at, campaign_plan_id',
          )
          .eq('campaign_plan_id', planId)
          .order('completed_at', ascending: false)
          .order('started_at', ascending: false);

      final now = DateTime.now();
      bool isSameLocalDay(DateTime? dt) {
        if (dt == null) return false;
        final local = dt.toLocal();
        return local.year == now.year &&
            local.month == now.month &&
            local.day == now.day;
      }

      final completedByRecipe =
          <String, List<KioskCompletedOrderSummaryModel>>{};
      final todayByRecipe = <String, List<KioskTodayOrderSummaryModel>>{};

      for (final raw in orderRows as List) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final recId = (m['recipe_id'] as String?)?.trim() ?? '';
        if (recId.isEmpty) continue;
        final status = (m['status'] as String?)?.trim() ?? 'planejado';
        final plannedDate = KioskProductionTargetModel.parseDate(
          m['planned_start_date'],
        );
        final startedAt = KioskProductionTargetModel.parseDate(m['started_at']);
        final completedAt = KioskProductionTargetModel.parseDate(
          m['completed_at'],
        );

        if (status == 'concluido') {
          (completedByRecipe[recId] ??= []).add(
            KioskCompletedOrderSummaryModel.fromMap(m),
          );
        }

        final isTodayOrder =
            isSameLocalDay(plannedDate) ||
            isSameLocalDay(startedAt) ||
            isSameLocalDay(completedAt) ||
            status == 'em_processo' ||
            status == 'em_cura';
        if (isTodayOrder) {
          (todayByRecipe[recId] ??= []).add(
            KioskTodayOrderSummaryModel.fromMap(m),
          );
        }
      }

      // 4. Monta cada KioskProductionTargetModel com os números totais da campanha
      final results = <KioskProductionTargetModel>[];
      for (final exp in expandedRows) {
        final recId = (exp['recipe_id'] as String?)?.trim() ?? '';
        final recMap = recipeMapById[recId];
        if (recMap == null) continue;
        final rawProd = recMap['products'];
        if (rawProd is! Map) continue;
        final prodMap = Map<String, dynamic>.from(rawProd);
        final product = ProductModel.fromSupabaseMap(prodMap);

        final rawRecName = (recMap['name'] as String?)?.trim();
        final prodName = (rawRecName != null && rawRecName.isNotEmpty)
            ? rawRecName
            : product.name;
        final rawLabelName = (prodMap['label_name'] as String?)?.trim();
        final labelName = (rawLabelName != null && rawLabelName.isNotEmpty)
            ? rawLabelName
            : product.name;
        final rawUnit = (exp['unit_label'] as String?)?.trim();
        final unitLabel = (rawUnit != null && rawUnit.isNotEmpty)
            ? rawUnit
            : ((recMap['yield_unit'] as String?)?.trim().isNotEmpty == true
                  ? (recMap['yield_unit'] as String).trim()
                  : (product.isEgg ? 'ovos' : 'un'));
        final boxCap = product.defaultBoxCapacity > 0
            ? product.defaultBoxCapacity
            : 50;

        final totalNeeded = KioskProductionTargetModel.parseQtyInt(
          exp['total_needed_qty'],
        );
        final directQty = KioskProductionTargetModel.parseQtyInt(
          exp['direct_qty'],
        );
        final dependencyQty = KioskProductionTargetModel.parseQtyInt(
          exp['dependency_qty'],
        );
        final isUsedInOthers =
            (exp['is_used_in_other_products'] as bool?) ?? (dependencyQty > 0);

        final rawOrigins = exp['origins'];
        final origins = <CampaignDemandOriginModel>[
          if (rawOrigins is List)
            for (final o in rawOrigins)
              if (o is Map)
                CampaignDemandOriginModel.fromMap(Map<String, dynamic>.from(o)),
        ];

        final completedList = completedByRecipe[recId] ?? const [];
        final todayList = todayByRecipe[recId] ?? const [];
        final completedQty = completedList.fold<int>(
          0,
          (sum, o) => sum + o.actualQty,
        );
        final remainingQty = totalNeeded > completedQty
            ? totalNeeded - completedQty
            : 0;
        final todayPlanned = todayList.fold<int>(
          0,
          (sum, o) => sum + o.plannedQty,
        );
        final todayCompleted = todayList
            .where((o) => o.isCompleted)
            .fold<int>(0, (sum, o) => sum + o.actualQty);
        final progressPct = totalNeeded <= 0
            ? (completedQty > 0 ? 100 : 0)
            : ((completedQty * 100) / totalNeeded).round().clamp(0, 100);

        results.add(
          KioskProductionTargetModel(
            recipeId: recId,
            recipeVersion: KioskProductionTargetModel.parseQtyInt(
              recMap['version'],
              fallback: 1,
            ),
            isDefaultRecipe: (recMap['is_default'] as bool?) ?? true,
            productId: product.id,
            productName: prodName,
            labelName: labelName,
            unitLabel: unitLabel,
            unitWeightGrams: product.unitWeightGrams,
            defaultBoxCapacity: boxCap,
            targetSource: 'campaign',
            hasTarget: totalNeeded > 0,
            hasCampaignTarget: totalNeeded > 0,
            hasOpenTodayOrder: todayList.any((o) => !o.isCompleted),
            campaignPlanId: planId,
            campaignName: planName,
            isUsedInOtherProducts: isUsedInOthers,
            targetQty: totalNeeded,
            directQty: directQty,
            dependencyQty: dependencyQty,
            completedQty: completedQty,
            remainingQty: remainingQty,
            progressPercent: progressPct,
            remainingBoxesCeil: remainingQty <= 0
                ? 0
                : ((remainingQty + boxCap - 1) ~/ boxCap),
            remainingFullBoxes: remainingQty ~/ boxCap,
            remainingLooseUnits: remainingQty % boxCap,
            todayPlannedQty: todayPlanned,
            todayCompletedQty: todayCompleted,
            origins: origins,
            completedOrders: completedList,
            todayOrders: todayList,
          ),
        );
      }

      return results;
    } catch (e) {
      debugPrint(
        'Aviso ao resolver metas da campanha vinculada ($planId): $e',
      );
      return const [];
    }
  }

  /// Fallback direto nas tabelas `material_explosion_demands` + `recipe_items` caso
  /// a RPC `expand_campaign_recipe_demands` ainda não tenha sido aplicada no Supabase.
  Future<List<Map<String, dynamic>>> _expandCampaignDemandsLocally(
    SupabaseClient client,
    String planId,
  ) async {
    try {
      final demands = await client
          .from('material_explosion_demands')
          .select('id, recipe_id, quantity, label')
          .eq('plan_id', planId)
          .gt('quantity', 0);

      final directTotals = <String, double>{};
      final depTotals = <String, double>{};
      final originsByRecipe = <String, List<Map<String, dynamic>>>{};

      final rootRecipeIds = <String>{};
      final demandList = <Map<String, dynamic>>[];
      for (final raw in demands as List) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final recId = (m['recipe_id'] as String?)?.trim() ?? '';
        final qty = (m['quantity'] as num?)?.toDouble() ?? 0.0;
        if (recId.isEmpty || qty <= 0) continue;
        rootRecipeIds.add(recId);
        demandList.add(m);
      }
      if (demandList.isEmpty) return const [];

      // Carrega sub-receitas e rendimentos para explosão recursiva
      final allSubItems = await client
          .from('recipe_items')
          .select(
            'recipe_id, component_id, quantity_per_yield, scrap_pct, recipe_unit_label',
          )
          .eq('component_type', 'sub_recipe');
      final subItemsByParent = <String, List<Map<String, dynamic>>>{};
      final allReferencedRecipeIds = <String>{...rootRecipeIds};
      for (final raw in allSubItems as List) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final parentId = (m['recipe_id'] as String?)?.trim() ?? '';
        final compId = (m['component_id'] as String?)?.trim() ?? '';
        if (parentId.isEmpty || compId.isEmpty) continue;
        (subItemsByParent[parentId] ??= []).add(m);
        allReferencedRecipeIds.add(parentId);
        allReferencedRecipeIds.add(compId);
      }

      final recipeMetaRows = await client
          .from('recipes')
          .select('id, name, yield_qty, yield_unit')
          .inFilter('id', allReferencedRecipeIds.toList());
      final recipeMeta = <String, Map<String, dynamic>>{};
      for (final raw in recipeMetaRows as List) {
        if (raw is Map) {
          final m = Map<String, dynamic>.from(raw);
          final id = (m['id'] as String?)?.trim();
          if (id != null && id.isNotEmpty) {
            recipeMeta[id] = m;
          }
        }
      }

      void walkSubRecipes({
        required String parentRecipeId,
        required double parentBatchQty,
        required String chainParentName,
        required String rootParentId,
        required Set<String> visited,
      }) {
        final children = subItemsByParent[parentRecipeId];
        if (children == null || children.isEmpty) return;
        final parentYield =
            (recipeMeta[parentRecipeId]?['yield_qty'] as num?)?.toDouble() ??
            1.0;
        final safeYield = parentYield > 0 ? parentYield : 1.0;

        for (final item in children) {
          final subId = (item['component_id'] as String?)?.trim() ?? '';
          if (subId.isEmpty || visited.contains(subId)) continue;
          final qtyPerYield =
              (item['quantity_per_yield'] as num?)?.toDouble() ?? 0.0;
          final scrapPct = (item['scrap_pct'] as num?)?.toDouble() ?? 0.0;
          final subQty = qtyPerYield * (1 + scrapPct) * (parentBatchQty / safeYield);
          if (subQty <= 0) continue;

          final subMeta = recipeMeta[subId];
          final subName =
              (subMeta?['name'] as String?)?.trim().isNotEmpty == true
              ? (subMeta!['name'] as String).trim()
              : 'Sub-receita';
          final unit =
              (item['recipe_unit_label'] as String?)?.trim().isNotEmpty == true
              ? (item['recipe_unit_label'] as String).trim()
              : ((subMeta?['yield_unit'] as String?)?.trim().isNotEmpty == true
                    ? (subMeta!['yield_unit'] as String).trim()
                    : 'un');

          depTotals[subId] = (depTotals[subId] ?? 0.0) + subQty;
          (originsByRecipe[subId] ??= []).add({
            'label':
                'Para $chainParentName (${KioskProductionTargetModel.formatQtyRaw(parentBatchQty)} un)',
            'quantity': subQty,
            'unit_label': unit,
            'is_sub_recipe_dependency': true,
            'parent_recipe_id': rootParentId,
            'parent_recipe_name': chainParentName,
          });

          walkSubRecipes(
            parentRecipeId: subId,
            parentBatchQty: subQty,
            chainParentName: '$chainParentName → $subName',
            rootParentId: rootParentId,
            visited: {...visited, subId},
          );
        }
      }

      for (final d in demandList) {
        final recId = (d['recipe_id'] as String).trim();
        final qty = (d['quantity'] as num).toDouble();
        final customLabel = (d['label'] as String?)?.trim() ?? '';
        final meta = recipeMeta[recId];
        final rootName =
            (meta?['name'] as String?)?.trim().isNotEmpty == true
            ? (meta!['name'] as String).trim()
            : 'Receita';
        final unit =
            (meta?['yield_unit'] as String?)?.trim().isNotEmpty == true
            ? (meta!['yield_unit'] as String).trim()
            : 'un';
        final isGeneric =
            customLabel.isEmpty ||
            customLabel.toLowerCase() == 'demanda' ||
            customLabel.toLowerCase() == rootName.toLowerCase();

        directTotals[recId] = (directTotals[recId] ?? 0.0) + qty;
        (originsByRecipe[recId] ??= []).add({
          'label': isGeneric
              ? 'Demanda direta'
              : 'Demanda direta ($customLabel)',
          'quantity': qty,
          'unit_label': unit,
          'is_sub_recipe_dependency': false,
          'parent_recipe_id': null,
          'parent_recipe_name': null,
        });

        walkSubRecipes(
          parentRecipeId: recId,
          parentBatchQty: qty,
          chainParentName: rootName,
          rootParentId: recId,
          visited: {recId},
        );
      }

      final allIds = {...directTotals.keys, ...depTotals.keys};
      return [
        for (final id in allIds)
          {
            'recipe_id': id,
            'unit_label':
                (recipeMeta[id]?['yield_unit'] as String?)?.trim().isNotEmpty ==
                    true
                ? (recipeMeta[id]!['yield_unit'] as String).trim()
                : 'un',
            'direct_qty': directTotals[id] ?? 0.0,
            'dependency_qty': depTotals[id] ?? 0.0,
            'total_needed_qty':
                (directTotals[id] ?? 0.0) + (depTotals[id] ?? 0.0),
            'is_used_in_other_products': (depTotals[id] ?? 0.0) > 0,
            'origins': originsByRecipe[id] ?? const [],
          },
      ];
    } catch (e) {
      debugPrint('Aviso no fallback local de explosão da campanha: $e');
      return const [];
    }
  }

  @override
  Future<ProductionOrderModel?> fetchLatestPreviousOrderWithProduction({
    required String productId,
    String? excludeOrderId,
  }) async {
    final client = _client;
    if (client == null || productId.trim().isEmpty) return null;

    try {
      final rows = await client
          .from('production_orders')
          .select('*, recipes(id, name, version, products(*))')
          .gt('actual_qty', 0)
          .order('completed_at', ascending: false)
          .order('started_at', ascending: false)
          .order('created_at', ascending: false)
          .limit(30);

      for (final row in rows as List) {
        final parsed = ProductionOrderModel.tryFromSupabaseMap(
          Map<String, dynamic>.from(row as Map),
        );
        if (parsed == null) continue;
        if (parsed.product.id != productId) continue;
        if (excludeOrderId != null && parsed.id == excludeOrderId) continue;
        if (parsed.actualQty > 0) {
          return parsed;
        }
      }
      return null;
    } catch (e) {
      debugPrint(
        'Aviso ao buscar OP anterior para fallback de sobra no Supabase: $e',
      );
      return null;
    }
  }

  @override
  Future<void> updateProductionOrderProgress({
    required String orderId,
    required int actualQty,
    required int scrapQty,
    bool markInProgress = false,
  }) async {
    final client = _client;
    if (client == null || orderId.trim().isEmpty) return;

    try {
      final payload = <String, dynamic>{
        'actual_qty': actualQty < 0 ? 0 : actualQty,
        'scrap_qty': scrapQty < 0 ? 0 : scrapQty,
      };
      if (markInProgress) {
        payload['status'] = 'em_processo';
        payload['started_at'] = DateTime.now().toUtc().toIso8601String();
      }
      await client
          .from('production_orders')
          .update(payload)
          .eq('id', orderId);
    } catch (e) {
      debugPrint('Aviso ao atualizar progresso da OP ($orderId) no Supabase: $e');
    }
  }

  @override
  Future<List<EquipmentModel>> fetchEquipments() async {
    final client = _client;
    if (client == null) return const [];

    final rows = await client
        .from('cost_centers')
        .select()
        .eq('type', 'equipamento')
        .eq('is_active', true)
        .order('name');

    return [
      for (final row in rows as List)
        EquipmentModel.fromSupabaseMap(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  Future<List<FreezerSensorBindingModel>> fetchFreezerSensorBindings() async {
    final client = _client;
    if (client == null) return const [];

    try {
      final rows = await client
          .from('freezer_sensor_bindings')
          .select('*, cost_centers(id, name, type)')
          .order('sensor_index');

      return [
        for (final row in rows as List)
          FreezerSensorBindingModel.fromSupabaseMap(
            Map<String, dynamic>.from(row as Map),
          ),
      ];
    } catch (e) {
      debugPrint('Aviso ao buscar freezer_sensor_bindings no Supabase: $e');
      return const [];
    }
  }

  @override
  Future<void> upsertFreezerSensorBinding(
    FreezerSensorBindingModel binding,
  ) async {
    final client = _client;
    if (client == null) return;

    await client.from('freezer_sensor_bindings').upsert({
      'sensor_key': binding.sensorKey,
      'sensor_index': binding.sensorIndex,
      'cost_center_id': binding.costCenterId,
      'custom_label': binding.customLabel,
      'target_temperature': binding.targetTemperature,
      'critical_temperature': binding.criticalTemperature,
      'default_cooling_seconds': binding.defaultCoolingSeconds,
      'unload_min_seconds': binding.unloadMinSeconds,
      'reload_min_seconds': binding.reloadMinSeconds,
      'inspection_threshold_seconds': binding.inspectionThresholdSeconds,
      'max_door_open_seconds': binding.maxDoorOpenSeconds,
    });
  }

  @override
  void subscribeRealtime({
    VoidCallback? onProductsChanged,
    VoidCallback? onProductionOrdersChanged,
    VoidCallback? onCampaignTargetsChanged,
    VoidCallback? onEquipmentsChanged,
    VoidCallback? onBindingsChanged,
  }) {
    final client = _client;
    if (client == null) return;

    _channel?.unsubscribe();
    final ch = client.channel('kiosk_catalog_sync');

    if (onProductsChanged != null) {
      ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'products',
        callback: (_) => onProductsChanged(),
      );
    }

    if (onProductionOrdersChanged != null ||
        onCampaignTargetsChanged != null) {
      ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'production_orders',
        callback: (_) {
          onProductionOrdersChanged?.call();
          onCampaignTargetsChanged?.call();
        },
      );
    }

    if (onCampaignTargetsChanged != null) {
      ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'material_explosion_plans',
        callback: (_) => onCampaignTargetsChanged(),
      );
      ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'material_explosion_demands',
        callback: (_) => onCampaignTargetsChanged(),
      );
    }

    if (onEquipmentsChanged != null) {
      ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'cost_centers',
        callback: (_) => onEquipmentsChanged(),
      );
    }

    if (onBindingsChanged != null) {
      ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'freezer_sensor_bindings',
        callback: (_) => onBindingsChanged(),
      );
    }

    ch.subscribe();
    _channel = ch;
  }

  @override
  void dispose() {
    _channel?.unsubscribe();
    _channel = null;
  }
}
