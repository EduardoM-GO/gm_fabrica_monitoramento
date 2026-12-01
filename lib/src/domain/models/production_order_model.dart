import 'package:gm_fabrica_monitoramento/src/domain/models/base_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/product_model.dart';

/// Ordem de Produção (OP) sincronizada da tabela `public.production_orders` do ERP no Supabase,
/// vinculada à receita (`public.recipes`) e ao produto (`public.products`).
/// Define o produto e a quantidade planejada (`plannedQty`) como Meta do Dia no Kiosk.
final class ProductionOrderModel extends BaseModel {
  final String recipeId;
  final String recipeName;
  final int recipeVersion;
  final ProductModel product;
  final int plannedQty;
  final int actualQty;
  final int scrapQty;
  final String status;
  final DateTime? plannedStartDate;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final String? finishedLotCode;
  final String? notes;
  final String? campaignPlanId;

  ProductionOrderModel({
    super.id,
    required this.recipeId,
    required this.recipeName,
    this.recipeVersion = 1,
    required this.product,
    required this.plannedQty,
    this.actualQty = 0,
    this.scrapQty = 0,
    this.status = 'planejado',
    this.plannedStartDate,
    this.startedAt,
    this.completedAt,
    this.finishedLotCode,
    this.notes,
    this.campaignPlanId,
  });

  bool get isInProgress => status == 'em_processo';
  bool get isPlanned => status == 'planejado';
  bool get isCompleted => status == 'concluido';
  bool get isOpenForKiosk => isInProgress || isPlanned;

  /// Verifica se a OP está agendada para a data informada (ou se foi iniciada hoje / está em processo).
  bool isScheduledForDate(DateTime date) {
    if (isInProgress) return true;
    final targetDate = plannedStartDate ?? startedAt;
    if (targetDate == null) return isPlanned;
    return targetDate.year == date.year &&
        targetDate.month == date.month &&
        targetDate.day == date.day;
  }

  static int _parseNumToInt(Object? raw, {int fallback = 0}) {
    if (raw == null) return fallback;
    if (raw is int) return raw;
    if (raw is num) return raw.round();
    if (raw is String) {
      final parsedDouble = double.tryParse(raw.trim().replaceAll(',', '.'));
      if (parsedDouble != null) return parsedDouble.round();
    }
    return fallback;
  }

  static DateTime? _parseDate(Object? raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw;
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim());
    }
    return null;
  }

  /// Constrói a OP a partir da linha do Supabase com join `recipes(*, products(*))`.
  static ProductionOrderModel? tryFromSupabaseMap(Map<String, dynamic> map) {
    final rawRecipe = map['recipes'];
    if (rawRecipe is! Map) return null;
    final recipeMap = Map<String, dynamic>.from(rawRecipe);

    final rawProduct = recipeMap['products'];
    if (rawProduct is! Map) return null;
    final productMap = Map<String, dynamic>.from(rawProduct);

    final product = ProductModel.fromSupabaseMap(productMap);
    final version = _parseNumToInt(recipeMap['version'], fallback: 1);
    final rawRecipeName = (recipeMap['name'] as String?)?.trim();
    final recipeName = (rawRecipeName != null && rawRecipeName.isNotEmpty)
        ? rawRecipeName
        : '${product.name} (v$version)';

    final planned = _parseNumToInt(map['planned_qty'], fallback: 0);
    if (planned <= 0) return null;

    return ProductionOrderModel(
      id: map['id'] as String?,
      recipeId: (map['recipe_id'] as String?) ?? (recipeMap['id'] as String? ?? ''),
      recipeName: recipeName,
      recipeVersion: version,
      product: product,
      plannedQty: planned,
      actualQty: _parseNumToInt(map['actual_qty'], fallback: 0),
      scrapQty: _parseNumToInt(map['scrap_qty'], fallback: 0),
      status: (map['status'] as String?)?.trim() ?? 'planejado',
      plannedStartDate: _parseDate(map['planned_start_date']),
      startedAt: _parseDate(map['started_at']),
      completedAt: _parseDate(map['completed_at']),
      finishedLotCode: (map['finished_lot_code'] as String?)?.trim(),
      notes: (map['notes'] as String?)?.trim(),
      campaignPlanId: (map['campaign_plan_id'] as String?)?.trim().isNotEmpty == true
          ? (map['campaign_plan_id'] as String).trim()
          : null,
    );
  }

  ProductionOrderModel copyWith({
    String? id,
    String? recipeId,
    String? recipeName,
    int? recipeVersion,
    ProductModel? product,
    int? plannedQty,
    int? actualQty,
    int? scrapQty,
    String? status,
    DateTime? plannedStartDate,
    DateTime? startedAt,
    DateTime? completedAt,
    String? finishedLotCode,
    String? notes,
    String? campaignPlanId,
  }) {
    return ProductionOrderModel(
      id: id ?? this.id,
      recipeId: recipeId ?? this.recipeId,
      recipeName: recipeName ?? this.recipeName,
      recipeVersion: recipeVersion ?? this.recipeVersion,
      product: product ?? this.product,
      plannedQty: plannedQty ?? this.plannedQty,
      actualQty: actualQty ?? this.actualQty,
      scrapQty: scrapQty ?? this.scrapQty,
      status: status ?? this.status,
      plannedStartDate: plannedStartDate ?? this.plannedStartDate,
      startedAt: startedAt ?? this.startedAt,
      completedAt: completedAt ?? this.completedAt,
      finishedLotCode: finishedLotCode ?? this.finishedLotCode,
      notes: notes ?? this.notes,
      campaignPlanId: campaignPlanId ?? this.campaignPlanId,
    );
  }
}
