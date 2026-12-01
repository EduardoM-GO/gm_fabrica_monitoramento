import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gm_fabrica_monitoramento/src/core/supabase/supabase_bootstrap.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/freezer_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/product_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/production_order_model.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Contrato de busca e sincronização de Produtos (`public.products`),
/// Ordens de Produção (`public.production_orders`) e Equipamentos
/// (`public.cost_centers` + `public.freezer_sensor_bindings`) no Supabase.
abstract interface class CatalogRemoteDatasource {
  bool get isAuthenticated;
  String? get currentUserEmail;

  Future<List<ProductModel>> fetchActiveProducts();
  Future<List<ProductionOrderModel>> fetchActiveProductionOrders();
  Future<ProductionOrderModel?> fetchLatestPreviousOrderWithProduction({
    required String productId,
    String? excludeOrderId,
  });
  Future<void> updateProductionOrderProgress({
    required String orderId,
    required int actualQty,
    required int scrapQty,
  });
  Future<List<EquipmentModel>> fetchEquipments();
  Future<List<FreezerSensorBindingModel>> fetchFreezerSensorBindings();

  Future<void> upsertFreezerSensorBinding(FreezerSensorBindingModel binding);

  void subscribeRealtime({
    VoidCallback? onProductsChanged,
    VoidCallback? onProductionOrdersChanged,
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
  }) async {
    final client = _client;
    if (client == null || orderId.trim().isEmpty) return;

    try {
      await client
          .from('production_orders')
          .update({
            'actual_qty': actualQty < 0 ? 0 : actualQty,
            'scrap_qty': scrapQty < 0 ? 0 : scrapQty,
          })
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

    if (onProductionOrdersChanged != null) {
      ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'production_orders',
        callback: (_) => onProductionOrdersChanged(),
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
