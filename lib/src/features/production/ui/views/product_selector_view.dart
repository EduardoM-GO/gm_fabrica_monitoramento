import 'package:material_ui/material_ui.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_breakpoints.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_motion.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_spacing.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_theme.dart';
import 'package:gm_fabrica_monitoramento/src/core/widgets/app_states.dart';
import 'package:gm_fabrica_monitoramento/src/core/widgets/kiosk_subpage_header.dart';
import 'package:gm_fabrica_monitoramento/src/core/widgets/status_badge.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/kiosk_production_target_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/product_model.dart';
import 'package:gm_fabrica_monitoramento/src/domain/models/production_order_model.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/view_models/egg_count_view_model.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/views/product_production_detail_view.dart';
import 'package:signals/signals_flutter.dart';

/// Tela completa para Seleção de Produto do Lote e Gerenciamento/Encerramento do Lote Ativo.
/// Substitui o antigo BottomSheet espremido por um painel de alta densidade em tela cheia.
final class ProductSelectorView extends StatefulWidget {
  final EggCountViewModel viewModel;

  const ProductSelectorView({super.key, required this.viewModel});

  @override
  State<ProductSelectorView> createState() => _ProductSelectorViewState();
}

class _ProductSelectorViewState extends State<ProductSelectorView> {
  static const String _eggFilterKey = '__eggs__';
  static const String _campaignFilterKey = '__campaign__';

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String? _selectedCategory = _eggFilterKey;

  @override
  void initState() {
    super.initState();
    widget.viewModel.refreshProducts();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _isEggCategoryName(String cat) {
    final lower = cat.trim().toLowerCase();
    return lower == 'ovo' || lower == 'ovos' || lower.contains('ovo');
  }

  List<String> _extractNonEggCategories(List<ProductModel> all) {
    final set = <String>{};
    for (final p in all) {
      final cat = p.category.trim();
      if (cat.isNotEmpty && !_isEggCategoryName(cat)) {
        set.add(cat);
      }
    }
    final list = set.toList()..sort();
    return list;
  }

  List<ProductModel> _filterProducts(
    List<ProductModel> all,
    Map<String, KioskProductionTargetModel> targetsByProduct,
  ) {
    final q = _searchQuery.trim().toLowerCase();
    final hasAnyEggs = all.any((p) => p.isEgg);
    final hasAnyCampaign = targetsByProduct.values.any(
      (t) => t.hasCampaignTarget,
    );
    String? effectiveCategory = _selectedCategory;
    if (effectiveCategory == _eggFilterKey && !hasAnyEggs) {
      effectiveCategory = null;
    } else if (effectiveCategory == _campaignFilterKey && !hasAnyCampaign) {
      effectiveCategory = hasAnyEggs ? _eggFilterKey : null;
    }

    final filtered = <ProductModel>[
      for (final p in all)
        if ((effectiveCategory == null ||
                (effectiveCategory == _eggFilterKey
                    ? p.isEgg
                    : (effectiveCategory == _campaignFilterKey
                          ? (targetsByProduct[p.id]?.hasCampaignTarget ?? false)
                          : p.category.toLowerCase() ==
                                effectiveCategory.toLowerCase()))) &&
            (q.isEmpty ||
                p.name.toLowerCase().contains(q) ||
                p.category.toLowerCase().contains(q) ||
                p.eanCode.toLowerCase().contains(q) ||
                '${p.unitWeightGrams}g'.contains(q)))
          p,
    ];

    // Ordena priorizando: OP aberta hoje -> Saldo pendente na campanha -> Cestas/Kits -> Ovos -> Meta concluída -> Alfabética
    filtered.sort((a, b) {
      final ta = targetsByProduct[a.id];
      final tb = targetsByProduct[b.id];

      final aOpenToday = ta?.hasOpenTodayOrder ?? false;
      final bOpenToday = tb?.hasOpenTodayOrder ?? false;
      if (aOpenToday != bOpenToday) {
        return aOpenToday ? -1 : 1;
      }

      final aPending = (ta?.remainingQty ?? 0) > 0;
      final bPending = (tb?.remainingQty ?? 0) > 0;
      if (aPending != bPending) {
        return aPending ? -1 : 1;
      }

      if (aPending && bPending) {
        final aUsedInKits = ta?.isUsedInOtherProducts ?? false;
        final bUsedInKits = tb?.isUsedInOtherProducts ?? false;
        if (aUsedInKits != bUsedInKits) {
          return aUsedInKits ? -1 : 1;
        }
      }

      if (a.isEgg != b.isEgg) {
        return a.isEgg ? -1 : 1;
      }

      final aHasTarget = ta?.hasTarget ?? false;
      final bHasTarget = tb?.hasTarget ?? false;
      if (aHasTarget != bHasTarget) {
        return aHasTarget ? -1 : 1;
      }

      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    return filtered;
  }

  void _openProductDetails(BuildContext context, ProductModel product) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ProductProductionDetailView(
          viewModel: widget.viewModel,
          product: product,
        ),
      ),
    );
  }

  Future<void> _confirmAndCloseBatch(BuildContext context) async {
    final activeBatch = widget.viewModel.activeBatch.value;
    if (activeBatch == null) return;

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: colorScheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: AppSpacing.borderRadiusLg,
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
        title: Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: colorScheme.error,
              size: 22,
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Text(
                'Encerrar Produção do Dia?',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'A produção de "${activeBatch.product.name}" permanece aberta automaticamente até o final do dia (00:00).\n\nDeseja realmente encerrar o lote atual agora ou prefere apenas selecionar outro produto?',
          style: theme.textTheme.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Manter Produção Aberta'),
          ),
          FilledButton.tonalIcon(
            key: const ValueKey('confirm_finish_active_batch_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: colorScheme.errorContainer,
              foregroundColor: colorScheme.onErrorContainer,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.stop_circle_outlined, size: 18),
            label: const Text(
              'Confirmar Encerramento',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await widget.viewModel.finishActiveBatch();
      if (context.mounted) Navigator.pop(context);
    }
  }

  Future<void> _confirmAndSwitchProduct(
    BuildContext context,
    ProductModel newProduct,
  ) async {
    final activeBatch = widget.viewModel.activeBatch.value;

    if (activeBatch == null) {
      await widget.viewModel.startBatch(newProduct);
      if (context.mounted) Navigator.pop(context);
      return;
    }

    if (activeBatch.product.id == newProduct.id) {
      if (context.mounted) Navigator.pop(context);
      return;
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: colorScheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: AppSpacing.borderRadiusLg,
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
        title: Row(
          children: [
            Icon(
              Icons.swap_horiz_rounded,
              color: colorScheme.primary,
              size: 22,
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Text(
                'Trocar Produto em Produção?',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'Produto atual: ${activeBatch.product.name}\nNovo produto: ${newProduct.name} (${newProduct.unitWeightGrams}g • Caixa: ${newProduct.defaultBoxCapacity} un)\n\nO lote anterior será salvo com a contagem atual e a produção continuará aberta até o final do dia com o novo produto (aplicando automaticamente eventual sobra anterior da 1ª caixa).',
          style: theme.textTheme.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            key: const ValueKey('confirm_switch_product_btn'),
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
            label: const Text(
              'Confirmar Troca de Produto',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await widget.viewModel.switchProduct(newProduct);
      if (context.mounted) Navigator.pop(context);
    }
  }

  Future<void> _confirmAndStartFromOrder(
    BuildContext context,
    ProductionOrderModel order,
  ) async {
    final activeBatch = widget.viewModel.activeBatch.value;
    final activeOrder = widget.viewModel.activeProductionOrder.value;
    if (activeBatch != null &&
        activeBatch.product.id == order.product.id &&
        activeOrder?.id == order.id) {
      if (context.mounted) Navigator.pop(context);
      return;
    }

    await widget.viewModel.startFromProductionOrder(order);
    if (context.mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isTablet = AppBreakpoints.isTabletKiosk(context);

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        top: false,
        bottom: false,
        child: SignalBuilder(
          builder: (context) {
            final allProducts = widget.viewModel.availableProducts.value;
            final targetsByProduct =
                widget.viewModel.productionTargetsByProduct.value;
            final activeCampaignName =
                widget.viewModel.activeCampaignName.value;
            final availableOrders =
                widget.viewModel.availableProductionOrders.value;
            final activeOrder = widget.viewModel.activeProductionOrder.value;
            final hasAnyEggs = allProducts.any((p) => p.isEgg);
            final hasAnyCampaign = targetsByProduct.values.any(
              (t) => t.hasCampaignTarget,
            );
            final nonEggCategories = _extractNonEggCategories(allProducts);
            final filteredProducts = _filterProducts(
              allProducts,
              targetsByProduct,
            );
            final isSyncing = widget.viewModel.isSyncingProducts.value;
            final syncError = widget.viewModel.productsSyncError.value;
            final activeBatch = widget.viewModel.activeBatch.value;
            final isLocked = activeBatch != null;
            String? effectiveCategory = _selectedCategory;
            if (effectiveCategory == _eggFilterKey && !hasAnyEggs) {
              effectiveCategory = null;
            } else if (effectiveCategory == _campaignFilterKey &&
                !hasAnyCampaign) {
              effectiveCategory = hasAnyEggs ? _eggFilterKey : null;
            }

            return Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isTablet ? AppSpacing.md : AppSpacing.sm,
                vertical: isTablet ? AppSpacing.xs : 6,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KioskSubpageHeader(
                    title: isLocked
                        ? 'LOTE EM ANDAMENTO'
                        : 'SELECIONAR PRODUTO DO LOTE',
                    subtitle: activeCampaignName != null
                        ? 'Campanha: $activeCampaignName • Toque no produto para produzir ou em Detalhes para analisar'
                        : (isLocked
                              ? 'A produção permanece aberta até o final do dia (00:00). Toque em outro produto para trocar.'
                              : 'Filtrado primeiramente por Ovos • Produção permanece ativa até o final do dia'),
                    icon: isLocked
                        ? Icons.inventory_rounded
                        : Icons.play_circle_fill_rounded,
                    eggViewModel: widget.viewModel,
                    backLabel: 'Voltar',
                    actions: [
                      IconButton(
                        key: const ValueKey('refresh_supabase_products_btn'),
                        visualDensity: isTablet
                            ? VisualDensity.standard
                            : VisualDensity.compact,
                        tooltip: 'Sincronizar produtos do Supabase',
                        onPressed: isSyncing
                            ? null
                            : () => widget.viewModel.refreshProducts(),
                        icon: isSyncing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                Icons.sync_rounded,
                                size: isTablet ? 22 : 18,
                              ),
                      ),
                      if (isLocked)
                        FilledButton.tonalIcon(
                          key: const ValueKey('finish_active_batch_btn'),
                          style: FilledButton.styleFrom(
                            visualDensity: isTablet
                                ? VisualDensity.standard
                                : VisualDensity.compact,
                            minimumSize: Size(0, isTablet ? 44 : 36),
                            backgroundColor: colorScheme.errorContainer,
                            foregroundColor: colorScheme.onErrorContainer,
                          ),
                          onPressed: () => _confirmAndCloseBatch(context),
                          icon: Icon(
                            Icons.stop_circle_outlined,
                            size: isTablet ? 18 : 16,
                          ),
                          label: Text(
                            'Encerrar Lote Atual',
                            style: TextStyle(
                              fontSize: isTablet ? 13.5 : 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                    ],
                  ),
                  SizedBox(height: isTablet ? AppSpacing.sm : 6),

                  // Banner de Lote Ativo (quando houver lote aberto)
                  if (isLocked) ...[
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: isTablet ? AppSpacing.md : AppSpacing.sm,
                        vertical: isTablet ? 10 : 8,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer.withValues(
                          alpha: 0.45,
                        ),
                        borderRadius: AppSpacing.borderRadiusMd,
                        border: Border.all(color: colorScheme.primary),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.verified_rounded,
                            size: isTablet ? 22 : 18,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Expanded(
                            child: Text(
                              'Ativo hoje até 23:59: ${activeBatch.product.name} (${activeBatch.product.unitWeightGrams}g • Caixa: ${activeBatch.product.defaultBoxCapacity} un)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: isTablet ? 13.5 : null,
                                fontWeight: FontWeight.w800,
                                color: colorScheme.onSurface,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          StatusBadge(
                            label:
                                widget.viewModel.hasProductTotalTarget.value
                                ? 'Falta: ${widget.viewModel.productTotalRemainingQty.value} • Feito: ${widget.viewModel.productTotalCompletedQty.value}/${widget.viewModel.productTotalTargetQty.value} (${widget.viewModel.productTotalPercent.value}%)'
                                : 'Total hoje: ${widget.viewModel.dailyNetCount.value} • Caixas: ${widget.viewModel.dailyCompletedBoxes.value}',
                            color: AppTheme.successGreen,
                            compact: !isTablet,
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: isTablet ? AppSpacing.sm : 6),
                  ],

                  // Faixa de Ordens de Produção (OPs) Lançadas no ERP (com Meta Planejada)
                  if (availableOrders.isNotEmpty) ...[
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: isTablet ? AppSpacing.sm : AppSpacing.xs,
                        vertical: isTablet ? 8 : 6,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerLow,
                        borderRadius: AppSpacing.borderRadiusMd,
                        border: Border.all(
                          color: AppTheme.cocoaGold.withValues(alpha: 0.55),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.flag_circle_rounded,
                                size: isTablet ? 18 : 15,
                                color: AppTheme.cocoaGold,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'ORDENS DE PRODUÇÃO DO DIA (META ERP SUPABASE)',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontWeight: FontWeight.w900,
                                    fontSize: isTablet ? 12 : 10.5,
                                    color: AppTheme.cocoaGold,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          SizedBox(
                            height: isTablet ? 64 : 54,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: availableOrders.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: AppSpacing.xs),
                              itemBuilder: (context, idx) {
                                final op = availableOrders[idx];
                                final isCurrentOp = activeOrder?.id == op.id;
                                return Card.outlined(
                                  margin: EdgeInsets.zero,
                                  color: isCurrentOp
                                      ? AppTheme.cocoaGold.withValues(
                                          alpha: 0.18,
                                        )
                                      : colorScheme.surfaceContainerHighest,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: AppSpacing.borderRadiusSm,
                                    side: BorderSide(
                                      color: isCurrentOp
                                          ? AppTheme.cocoaGold
                                          : colorScheme.outlineVariant,
                                      width: isCurrentOp ? 1.8 : 1.0,
                                    ),
                                  ),
                                  child: InkWell(
                                    key: ValueKey('select_op_card_${op.id}'),
                                    borderRadius: AppSpacing.borderRadiusSm,
                                    onTap: () =>
                                        _confirmAndStartFromOrder(context, op),
                                    child: Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: isTablet ? 14 : 10,
                                        vertical: isTablet ? 8 : 6,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Text(
                                                op.product.name,
                                                style: theme
                                                    .textTheme
                                                    .labelMedium
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w900,
                                                      fontSize: isTablet
                                                          ? 13.5
                                                          : 12,
                                                      color:
                                                          colorScheme.onSurface,
                                                    ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                'Meta: ${op.plannedQty} ovos${op.finishedLotCode != null ? ' • Lote: ${op.finishedLotCode}' : ''}',
                                                style: theme
                                                    .textTheme
                                                    .labelSmall
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      fontSize: isTablet
                                                          ? 11.5
                                                          : 10,
                                                      color: AppTheme.cocoaGold,
                                                      fontFeatures: const [
                                                        FontFeature.tabularFigures(),
                                                      ],
                                                    ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(width: 10),
                                          Icon(
                                            isCurrentOp
                                                ? Icons.check_circle_rounded
                                                : Icons.play_circle_fill_rounded,
                                            size: isTablet ? 22 : 18,
                                            color: isCurrentOp
                                                ? AppTheme.successGreen
                                                : AppTheme.cocoaGold,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: isTablet ? AppSpacing.sm : 6),
                  ],

                  // Barra de Busca + Chips de Categoria (Ovos selecionado por padrão em 1º lugar)
                  if (allProducts.isNotEmpty) ...[
                    Row(
                      children: [
                        Expanded(
                          flex: 5,
                          child: SizedBox(
                            height: isTablet ? 44 : 36,
                            child: TextField(
                              key: const ValueKey('product_search_input'),
                              controller: _searchController,
                              onChanged: (v) =>
                                  setState(() => _searchQuery = v),
                              style: TextStyle(fontSize: isTablet ? 14 : 12.5),
                              decoration: InputDecoration(
                                hintText:
                                    'Buscar ovo ou produto por nome, categoria ou gramas...',
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  size: isTablet ? 20 : 16,
                                ),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _searchQuery = '');
                                        },
                                        icon: Icon(
                                          Icons.clear_rounded,
                                          size: isTablet ? 18 : 15,
                                        ),
                                      )
                                    : null,
                                isDense: !isTablet,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: isTablet ? 14 : 10,
                                  vertical: isTablet ? 10 : 8,
                                ),
                                filled: true,
                                fillColor: colorScheme.surfaceContainer,
                                border: OutlineInputBorder(
                                  borderRadius: AppSpacing.borderRadiusSm,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          flex: 5,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                if (hasAnyEggs) ...[
                                  FilterChip(
                                    key: const ValueKey('filter_chip_ovos'),
                                    label: Text(
                                      'OVOS',
                                      style: TextStyle(
                                        fontSize: isTablet ? 12.5 : 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    selected:
                                        effectiveCategory == _eggFilterKey,
                                    visualDensity: isTablet
                                        ? VisualDensity.standard
                                        : VisualDensity.compact,
                                    onSelected: (_) => setState(
                                      () => _selectedCategory = _eggFilterKey,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                if (hasAnyCampaign) ...[
                                  FilterChip(
                                    key: const ValueKey(
                                      'filter_chip_campanha',
                                    ),
                                    label: Text(
                                      'CAMPANHA',
                                      style: TextStyle(
                                        fontSize: isTablet ? 12.5 : 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    selected:
                                        effectiveCategory == _campaignFilterKey,
                                    visualDensity: isTablet
                                        ? VisualDensity.standard
                                        : VisualDensity.compact,
                                    onSelected: (_) => setState(
                                      () => _selectedCategory =
                                          _campaignFilterKey,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                FilterChip(
                                  key: const ValueKey('filter_chip_todos'),
                                  label: Text(
                                    'Todos',
                                    style: TextStyle(
                                      fontSize: isTablet ? 12.5 : 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  selected: effectiveCategory == null,
                                  visualDensity: isTablet
                                      ? VisualDensity.standard
                                      : VisualDensity.compact,
                                  onSelected: (_) => setState(
                                    () => _selectedCategory = null,
                                  ),
                                ),
                                for (final cat in nonEggCategories) ...[
                                  const SizedBox(width: 6),
                                  FilterChip(
                                    key: ValueKey('filter_chip_$cat'),
                                    label: Text(
                                      cat.toUpperCase(),
                                      style: TextStyle(
                                        fontSize: isTablet ? 12.5 : 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    selected: effectiveCategory == cat,
                                    visualDensity: isTablet
                                        ? VisualDensity.standard
                                        : VisualDensity.compact,
                                    onSelected: (sel) => setState(
                                      () => _selectedCategory = sel
                                          ? cat
                                          : (hasAnyEggs ? _eggFilterKey : null),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: isTablet ? AppSpacing.sm : 6),
                  ],

                  // Área principal: Grid de Produtos ocupando toda a largura
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        if (isSyncing && allProducts.isEmpty) {
                          return const Center(
                            child: AppLoadingState(
                              label: 'Buscando produtos ativos no Supabase...',
                            ),
                          );
                        }
                        if (allProducts.isEmpty) {
                          return Center(
                            child: AppEmptyState(
                              icon: Icons.inventory_2_outlined,
                              title: 'Nenhum produto sincronizado do Supabase',
                              subtitle:
                                  syncError ??
                                  'Verifique a conexão/login do Kiosk com o Supabase ou cadastre produtos ativos no ERP.',
                              action: FilledButton.tonalIcon(
                                onPressed: isSyncing
                                    ? null
                                    : () => widget.viewModel.refreshProducts(),
                                icon: const Icon(Icons.sync_rounded, size: 18),
                                label: const Text('Sincronizar Agora'),
                              ),
                            ),
                          );
                        }
                        if (filteredProducts.isEmpty) {
                          return const Center(
                            child: AppEmptyState(
                              icon: Icons.search_off_rounded,
                              title: 'Nenhum produto encontrado para a busca',
                              subtitle: 'Tente outro termo de pesquisa.',
                            ),
                          );
                        }

                        return LayoutBuilder(
                          builder: (context, constraints) {
                            final cols =
                                constraints.maxWidth >=
                                    AppBreakpoints.expandedMax
                                ? 3
                                : (constraints.maxWidth >=
                                          AppBreakpoints.compactMax
                                      ? 2
                                      : 1);

                            return GridView.builder(
                              padding: const EdgeInsets.only(bottom: 4),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: cols,
                                    mainAxisSpacing:
                                        isTablet ? AppSpacing.sm : AppSpacing.xs,
                                    crossAxisSpacing:
                                        isTablet ? AppSpacing.sm : AppSpacing.xs,
                                    mainAxisExtent: isTablet ? 148 : 118,
                                  ),
                              itemCount: filteredProducts.length,
                              itemBuilder: (context, index) {
                                final product = filteredProducts[index];
                                final isCurrent =
                                    activeBatch?.product.id == product.id;
                                final target = targetsByProduct[product.id];
                                final todayProdNet = widget.viewModel
                                    .todayNetForProduct(product.id);

                                return _ProductCatalogCard(
                                  product: product,
                                  target: target,
                                  todayProdNet: todayProdNet,
                                  isCurrent: isCurrent,
                                  isLocked: isLocked,
                                  isTablet: isTablet,
                                  onSelectProduct: () =>
                                      _confirmAndSwitchProduct(
                                        context,
                                        product,
                                      ),
                                  onOpenDetails: () =>
                                      _openProductDetails(context, product),
                                );
                              },
                            );
                          },
                        );
                      },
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

final class _ProductCatalogCard extends StatelessWidget {
  final ProductModel product;
  final KioskProductionTargetModel? target;
  final int todayProdNet;
  final bool isCurrent;
  final bool isLocked;
  final bool isTablet;
  final VoidCallback onSelectProduct;
  final VoidCallback onOpenDetails;

  const _ProductCatalogCard({
    required this.product,
    required this.target,
    required this.todayProdNet,
    required this.isCurrent,
    required this.isLocked,
    required this.isTablet,
    required this.onSelectProduct,
    required this.onOpenDetails,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasTarget =
        target != null &&
        target!.hasCampaignTarget &&
        (target!.targetQty ?? 0) > 0;
    final isDone = hasTarget && target!.isTargetCompleted;
    final accentColor = isDone ? AppTheme.successGreen : colorScheme.primary;

    return Card.outlined(
      margin: EdgeInsets.zero,
      color: isCurrent
          ? colorScheme.primaryContainer
          : colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: AppSpacing.borderRadiusMd,
        side: BorderSide(
          color: isCurrent ? colorScheme.primary : colorScheme.outlineVariant,
          width: isCurrent ? 2.0 : 1.0,
        ),
      ),
      child: InkWell(
        borderRadius: AppSpacing.borderRadiusMd,
        onTap: onSelectProduct,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isTablet ? AppSpacing.md : AppSpacing.sm,
            vertical: isTablet ? 10 : 7,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Linha 1: Nome do Produto + Ícone Cesta/Kit + Botão Tonal 'Detalhes' + Ícone de Ação
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            product.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w900,
                              fontSize: isTablet ? 14.5 : 12.5,
                              color: isCurrent
                                  ? colorScheme.onPrimaryContainer
                                  : colorScheme.onSurface,
                            ),
                          ),
                        ),
                        if (target?.isUsedInOtherProducts == true) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.redeem_rounded,
                            size: isTablet ? 15 : 13,
                            color: colorScheme.secondary,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.tonalIcon(
                    key: ValueKey('product_detail_btn_${product.id}'),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: Size(0, isTablet ? 32 : 26),
                      padding: EdgeInsets.symmetric(
                        horizontal: isTablet ? 10 : 7,
                        vertical: 2,
                      ),
                      backgroundColor: colorScheme.surfaceContainerLow,
                      foregroundColor: colorScheme.onSurface,
                    ),
                    onPressed: onOpenDetails,
                    icon: Icon(
                      Icons.analytics_outlined,
                      size: isTablet ? 15 : 13,
                      color: colorScheme.primary,
                    ),
                    label: Text(
                      'Detalhes',
                      style: TextStyle(
                        fontSize: isTablet ? 11.5 : 10,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    isCurrent
                        ? Icons.check_circle_rounded
                        : (isLocked
                              ? Icons.swap_horiz_rounded
                              : Icons.play_circle_outline_rounded),
                    size: isTablet ? 20 : 16,
                    color: colorScheme.primary,
                  ),
                ],
              ),

              // Linha 2: Produção (Meta / Feito / Falta + Barra de Progresso)
              if (hasTarget)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            isDone
                                ? 'Concluído (100%)'
                                : 'Falta: ${target!.remainingQty} (${target!.remainingBoxesShortLabel})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w900,
                              fontSize: isTablet ? 12.5 : 10.5,
                              color: accentColor,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Feito: ${target!.completedQty} / ${target!.targetQty}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            fontSize: isTablet ? 12 : 10,
                            color: isCurrent
                                ? colorScheme.onPrimaryContainer
                                : colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: isTablet ? 5 : 3),
                    SmoothProgressBar(
                      value: target!.progressFraction,
                      minHeight: isTablet ? 6 : 4.5,
                      progressColor: accentColor,
                      backgroundColor: colorScheme.surfaceContainerLow,
                      borderRadius: AppSpacing.borderRadiusXs,
                    ),
                  ],
                )
              else
                Text(
                  todayProdNet > 0
                      ? 'Feito hoje: $todayProdNet un • Sem meta na campanha'
                      : 'Sem meta ativa na campanha',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: isTablet ? 11.5 : 10,
                    fontWeight: todayProdNet > 0
                        ? FontWeight.w800
                        : FontWeight.w600,
                    color: todayProdNet > 0
                        ? AppTheme.successGreen
                        : colorScheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),

              // Linha 3: Gramatura + Caixa + Categoria
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      '${product.unitWeightGrams}g • Caixa: ${product.defaultBoxCapacity} un',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: isTablet ? 12 : 10.5,
                        fontWeight: FontWeight.w700,
                        color: isCurrent
                            ? colorScheme.onPrimaryContainer.withValues(
                                alpha: 0.9,
                              )
                            : colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: isTablet ? 7 : 5,
                      vertical: isTablet ? 2.5 : 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainer,
                      borderRadius: AppSpacing.borderRadiusXs,
                    ),
                    child: Text(
                      product.category.toUpperCase(),
                      style: TextStyle(
                        fontSize: isTablet ? 10.5 : 9,
                        fontWeight: FontWeight.w800,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
