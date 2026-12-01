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
import 'package:gm_fabrica_monitoramento/src/features/production/ui/view_models/egg_count_view_model.dart';
import 'package:intl/intl.dart';
import 'package:signals/signals_flutter.dart';

/// Tela Master-Detail Material 3 de Detalhamento de Produção do Produto no Kiosk.
/// Exibe à esquerda o resumo consolidado em tempo real (Falta fazer em unidades e caixas,
/// Feito vs Meta Total, Produção de Hoje e ação de iniciar/trocar lote) e à direita as abas
/// operacionais (Origem da Meta direta + cestas/kits e OPs de Hoje / Lotes Concluídos).
final class ProductProductionDetailView extends StatefulWidget {
  final EggCountViewModel viewModel;
  final ProductModel product;

  const ProductProductionDetailView({
    super.key,
    required this.viewModel,
    required this.product,
  });

  @override
  State<ProductProductionDetailView> createState() =>
      _ProductProductionDetailViewState();
}

enum _DetailSection { origins, ordersAndBatches }

class _ProductProductionDetailViewState
    extends State<ProductProductionDetailView> {
  _DetailSection _selectedSection = _DetailSection.origins;
  bool _isLoadingDetail = false;

  @override
  void initState() {
    super.initState();
    _refreshDetail();
  }

  Future<void> _refreshDetail() async {
    if (!mounted) return;
    setState(() => _isLoadingDetail = true);
    await widget.viewModel.fetchProductTargetDetail(widget.product.id);
    if (mounted) {
      setState(() => _isLoadingDetail = false);
    }
  }

  Future<void> _startOrSwitchToProduct(BuildContext context) async {
    final activeBatch = widget.viewModel.activeBatch.value;
    if (activeBatch == null) {
      await widget.viewModel.startBatch(widget.product);
      if (context.mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
      return;
    }

    if (activeBatch.product.id == widget.product.id) {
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
          'Produto atual: ${activeBatch.product.name}\n'
          'Novo produto: ${widget.product.name} (${widget.product.unitWeightGrams}g • Caixa: ${widget.product.defaultBoxCapacity} un)\n\n'
          'O lote anterior será salvo com a contagem atual e a produção continuará aberta com o novo produto.',
          style: theme.textTheme.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            key: const ValueKey('detail_confirm_switch_product_btn'),
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
            label: const Text(
              'Confirmar Troca',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await widget.viewModel.switchProduct(widget.product);
      if (context.mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isTablet = AppBreakpoints.isTabletKiosk(context);

    return Scaffold(
      key: const ValueKey('product_production_detail_view'),
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        top: false,
        bottom: false,
        child: SignalBuilder(
          builder: (context) {
            final target =
                widget.viewModel.productionTargetsByProduct.value[
                  widget.product.id
                ];
            final activeBatch = widget.viewModel.activeBatch.value;
            final isCurrentlyActive =
                activeBatch?.product.id == widget.product.id;
            final todayNet = widget.viewModel.todayNetForProduct(
              widget.product.id,
            );
            final campaignLabel = target?.campaignName?.trim();

            final subtitleParts = <String>[
              '${widget.product.unitWeightGrams}g',
              'Caixa: ${target?.defaultBoxCapacity ?? widget.product.defaultBoxCapacity} un',
              if (campaignLabel != null && campaignLabel.isNotEmpty)
                'Campanha: $campaignLabel',
            ];

            return Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isTablet ? AppSpacing.md : AppSpacing.sm,
                vertical: isTablet ? AppSpacing.xs : 6,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KioskSubpageHeader(
                    title: widget.product.name.toUpperCase(),
                    subtitle: subtitleParts.join(' • '),
                    icon: Icons.analytics_rounded,
                    eggViewModel: widget.viewModel,
                    backLabel: 'Voltar',
                    actions: [
                      IconButton.filledTonal(
                        key: const ValueKey('refresh_product_detail_btn'),
                        visualDensity: isTablet
                            ? VisualDensity.standard
                            : VisualDensity.compact,
                        tooltip: 'Atualizar dados da produção',
                        onPressed: _isLoadingDetail ? null : _refreshDetail,
                        icon: _isLoadingDetail
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                Icons.sync_rounded,
                                size: isTablet ? 20 : 16,
                              ),
                      ),
                    ],
                  ),
                  SizedBox(height: isTablet ? AppSpacing.sm : 6),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        if (_isLoadingDetail && target == null) {
                          return const Center(
                            child: AppLoadingState(
                              label:
                                  'Consultando metas e lotes deste produto no Supabase...',
                            ),
                          );
                        }

                        final useMasterDetail =
                            constraints.maxWidth >= AppBreakpoints.compactMax;

                        final leftSummaryPane = _MasterSummaryColumn(
                          product: widget.product,
                          target: target,
                          todayLocalNet: todayNet,
                          isCurrentlyActive: isCurrentlyActive,
                          hasAnyActiveBatch: activeBatch != null,
                          isTablet: isTablet,
                          scrollable: !useMasterDetail,
                          onStartOrSwitch: () =>
                              _startOrSwitchToProduct(context),
                        );

                        final rightDetailPane = _DetailOperationalColumn(
                          product: widget.product,
                          target: target,
                          selectedSection: _selectedSection,
                          isTablet: isTablet,
                          onSectionChanged: (next) =>
                              setState(() => _selectedSection = next),
                        );

                        if (useMasterDetail) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(flex: 38, child: leftSummaryPane),
                              SizedBox(
                                width: isTablet ? AppSpacing.md : AppSpacing.sm,
                              ),
                              Expanded(flex: 62, child: rightDetailPane),
                            ],
                          );
                        }

                        return SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              leftSummaryPane,
                              const SizedBox(height: AppSpacing.sm),
                              SizedBox(height: 420, child: rightDetailPane),
                            ],
                          ),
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

final class _MasterSummaryColumn extends StatelessWidget {
  final ProductModel product;
  final KioskProductionTargetModel? target;
  final int todayLocalNet;
  final bool isCurrentlyActive;
  final bool hasAnyActiveBatch;
  final bool isTablet;
  final bool scrollable;
  final VoidCallback onStartOrSwitch;

  const _MasterSummaryColumn({
    required this.product,
    required this.target,
    required this.todayLocalNet,
    required this.isCurrentlyActive,
    required this.hasAnyActiveBatch,
    required this.isTablet,
    required this.scrollable,
    required this.onStartOrSwitch,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasTarget =
        target != null &&
        target!.hasCampaignTarget &&
        (target!.targetQty ?? 0) > 0;
    final unit = target?.unitLabel ?? (product.isEgg ? 'ovos' : 'un');
    final boxCap = target?.defaultBoxCapacity ?? product.defaultBoxCapacity;
    final remaining = target?.remainingQty ?? 0;
    final completed = target?.completedQty ?? todayLocalNet;
    final total = target?.targetQty ?? 0;
    final pct = target?.progressPercent ?? 0;
    final isDone = hasTarget && remaining <= 0;
    final todayDone = target != null
        ? (todayLocalNet > target!.todayCompletedQty
              ? todayLocalNet
              : target!.todayCompletedQty)
        : todayLocalNet;
    final todayPlanned = target?.todayPlannedQty ?? 0;

    final content = Column(
      mainAxisSize: scrollable ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Tags de contexto: Fonte da Meta + Cestas/Kits
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            StatusBadge(
              label: hasTarget
                  ? (target!.campaignName?.isNotEmpty == true
                        ? target!.campaignName!.toUpperCase()
                        : 'CAMPANHA VINCULADA')
                  : 'SEM CAMPANHA VINCULADA',
              color: hasTarget ? colorScheme.primary : AppTheme.textMuted,
              icon: hasTarget
                  ? Icons.campaign_rounded
                  : Icons.assignment_outlined,
              compact: !isTablet,
            ),
            if (target?.isUsedInOtherProducts == true)
              StatusBadge(
                label: 'USADO EM CESTAS / KITS',
                color: colorScheme.secondary,
                icon: Icons.redeem_rounded,
                compact: !isTablet,
              ),
          ],
        ),
        SizedBox(height: isTablet ? AppSpacing.sm : 6),

        // Destaque principal: Quanto Falta Fazer + Conversão em Caixas
        if (scrollable)
          _buildRemainingHeroCard(
            context: context,
            hasTarget: hasTarget,
            isDone: isDone,
            remaining: remaining,
            completed: completed,
            total: total,
            pct: pct,
            unit: unit,
            boxCap: boxCap,
          )
        else
          Expanded(
            child: _buildRemainingHeroCard(
              context: context,
              hasTarget: hasTarget,
              isDone: isDone,
              remaining: remaining,
              completed: completed,
              total: total,
              pct: pct,
              unit: unit,
              boxCap: boxCap,
            ),
          ),

        SizedBox(height: isTablet ? AppSpacing.sm : 6),

        // Resumo do Turno de Hoje
        Card.filled(
          color: colorScheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: AppSpacing.borderRadiusMd,
            side: BorderSide(
              color: colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: isTablet ? AppSpacing.md : AppSpacing.sm,
              vertical: isTablet ? 10 : 8,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.today_rounded,
                      size: isTablet ? 18 : 15,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'PRODUÇÃO DE HOJE',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                        fontSize: isTablet ? 12 : 10.5,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                Flexible(
                  child: Text(
                    todayPlanned > 0
                        ? '$todayDone / $todayPlanned $unit (meta do dia)'
                        : '$todayDone $unit hoje',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w900,
                      fontSize: isTablet ? 13.5 : 11.5,
                      color: colorScheme.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        SizedBox(height: isTablet ? AppSpacing.sm : 6),

        // Botão de ação operacional
        if (isCurrentlyActive)
          Card.outlined(
            color: colorScheme.primaryContainer.withValues(alpha: 0.55),
            shape: RoundedRectangleBorder(
              borderRadius: AppSpacing.borderRadiusMd,
              side: BorderSide(color: colorScheme.primary, width: 1.5),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: isTablet ? 12 : 8,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.sensors_rounded,
                    size: isTablet ? 20 : 16,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'EM PRODUÇÃO AGORA NA ESTEIRA',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                        fontSize: isTablet ? 13.5 : 11.5,
                        color: colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          FilledButton.icon(
            key: const ValueKey('detail_start_or_switch_product_btn'),
            style: FilledButton.styleFrom(
              minimumSize: Size.fromHeight(isTablet ? 48 : 40),
              shape: RoundedRectangleBorder(
                borderRadius: AppSpacing.borderRadiusMd,
              ),
            ),
            onPressed: onStartOrSwitch,
            icon: Icon(
              hasAnyActiveBatch
                  ? Icons.swap_horiz_rounded
                  : Icons.play_arrow_rounded,
              size: isTablet ? 20 : 18,
            ),
            label: Text(
              hasAnyActiveBatch
                  ? 'TROCAR PARA ESTE PRODUTO'
                  : 'INICIAR LOTE DESTE PRODUTO',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: isTablet ? 13.5 : 12,
              ),
            ),
          ),
      ],
    );

    return Card.outlined(
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: AppSpacing.borderRadiusLg,
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: EdgeInsets.all(isTablet ? AppSpacing.md : AppSpacing.sm),
        child: content,
      ),
    );
  }

  Widget _buildRemainingHeroCard({
    required BuildContext context,
    required bool hasTarget,
    required bool isDone,
    required int remaining,
    required int completed,
    required int total,
    required int pct,
    required String unit,
    required int boxCap,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final accentColor = isDone ? AppTheme.successGreen : colorScheme.primary;

    return Card.outlined(
      color: isDone
          ? AppTheme.successGreen.withValues(alpha: 0.12)
          : colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
      shape: RoundedRectangleBorder(
        borderRadius: AppSpacing.borderRadiusMd,
        side: BorderSide(
          color: accentColor.withValues(alpha: isDone ? 0.8 : 0.45),
          width: isDone ? 1.6 : 1.0,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(isTablet ? AppSpacing.md : AppSpacing.sm),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              hasTarget
                  ? (isDone ? 'CAMPANHA CONCLUÍDA' : 'FALTA NA CAMPANHA')
                  : 'SEM CAMPANHA VINCULADA',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w900,
                letterSpacing: 0.6,
                fontSize: isTablet ? 12 : 10.5,
                color: hasTarget ? accentColor : colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    hasTarget ? '$remaining' : '$completed',
                    style: theme.textTheme.displayMedium?.copyWith(
                      fontFamily: AppTheme.fontHeading,
                      fontWeight: FontWeight.w900,
                      fontSize: isTablet ? 52 : 36,
                      height: 1.0,
                      color: hasTarget ? accentColor : colorScheme.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    hasTarget ? unit : '$unit feitos hoje',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      fontSize: isTablet ? 18 : 14,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (hasTarget) ...[
              const SizedBox(height: 2),
              Text(
                target!.remainingBoxesDetailedLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  fontSize: isTablet ? 13 : 11,
                  color: colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              SizedBox(height: isTablet ? 10 : 6),
              SmoothProgressBar(
                value: target!.progressFraction,
                minHeight: isTablet ? 10 : 7,
                progressColor: accentColor,
                backgroundColor: colorScheme.surfaceContainerLow,
                borderRadius: AppSpacing.borderRadiusXs,
              ),
              SizedBox(height: isTablet ? 10 : 6),
              Row(
                children: [
                  Expanded(
                    child: _MetricMiniTile(
                      label: 'JÁ FEITO ($pct%)',
                      value: '$completed $unit',
                      sublabel: '${completed ~/ boxCap} cx fechadas',
                      valueColor: AppTheme.successGreen,
                      isTablet: isTablet,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: _MetricMiniTile(
                      label: 'META TOTAL',
                      value: '$total $unit',
                      sublabel:
                          '${(total + boxCap - 1) ~/ boxCap} cx estimadas',
                      valueColor: colorScheme.onSurface,
                      isTablet: isTablet,
                      alignEnd: true,
                    ),
                  ),
                ],
              ),
            ] else ...[
              const SizedBox(height: 6),
              Text(
                'Esta operação não está vinculada a uma campanha ativa. Quando vinculada, o saldo total da campanha aparecerá aqui.',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: isTablet ? 12.5 : 11,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

final class _MetricMiniTile extends StatelessWidget {
  final String label;
  final String value;
  final String sublabel;
  final Color valueColor;
  final bool isTablet;
  final bool alignEnd;

  const _MetricMiniTile({
    required this.label,
    required this.value,
    required this.sublabel,
    required this.valueColor,
    required this.isTablet,
    this.alignEnd = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final align = alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isTablet ? 10 : 8,
        vertical: isTablet ? 8 : 5,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: AppSpacing.borderRadiusSm,
      ),
      child: Column(
        crossAxisAlignment: align,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: isTablet ? 10.5 : 9.5,
              fontWeight: FontWeight.w800,
              color: colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w900,
              fontSize: isTablet ? 15 : 12.5,
              color: valueColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Text(
            sublabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: isTablet ? 10.5 : 9,
              color: colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

final class _DetailOperationalColumn extends StatelessWidget {
  final ProductModel product;
  final KioskProductionTargetModel? target;
  final _DetailSection selectedSection;
  final bool isTablet;
  final ValueChanged<_DetailSection> onSectionChanged;

  const _DetailOperationalColumn({
    required this.product,
    required this.target,
    required this.selectedSection,
    required this.isTablet,
    required this.onSectionChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final originsCount = target?.origins.length ?? 0;
    final historyCount =
        (target?.todayOrders.length ?? 0) +
        (target?.completedOrders.length ?? 0);

    return Card.outlined(
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: AppSpacing.borderRadiusLg,
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: EdgeInsets.all(isTablet ? AppSpacing.md : AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<_DetailSection>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment<_DetailSection>(
                  value: _DetailSection.origins,
                  icon: Icon(
                    Icons.account_tree_rounded,
                    size: isTablet ? 18 : 15,
                  ),
                  label: Text(
                    originsCount > 0
                        ? 'Origem da Meta ($originsCount)'
                        : 'Origem da Meta',
                    style: TextStyle(
                      fontSize: isTablet ? 13 : 11.5,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                ButtonSegment<_DetailSection>(
                  value: _DetailSection.ordersAndBatches,
                  icon: Icon(Icons.fact_check_rounded, size: isTablet ? 18 : 15),
                  label: Text(
                    historyCount > 0
                        ? 'OPs de Hoje & Lotes ($historyCount)'
                        : 'OPs de Hoje & Lotes',
                    style: TextStyle(
                      fontSize: isTablet ? 13 : 11.5,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
              selected: {selectedSection},
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) {
                  onSectionChanged(selection.first);
                }
              },
            ),
            SizedBox(height: isTablet ? AppSpacing.sm : 6),
            Expanded(
              child: switch (selectedSection) {
                _DetailSection.origins => _OriginsSectionBody(
                  target: target,
                  isTablet: isTablet,
                ),
                _DetailSection.ordersAndBatches => _OrdersAndBatchesSectionBody(
                  target: target,
                  product: product,
                  isTablet: isTablet,
                ),
              },
            ),
          ],
        ),
      ),
    );
  }
}

final class _OriginsSectionBody extends StatelessWidget {
  final KioskProductionTargetModel? target;
  final bool isTablet;

  const _OriginsSectionBody({required this.target, required this.isTablet});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final origins = target?.origins ?? const [];

    if (target == null || !target!.hasTarget || origins.isEmpty) {
      return const Center(
        child: AppEmptyState(
          icon: Icons.account_tree_outlined,
          title: 'Sem composição de meta ativa',
          subtitle:
              'Quando este produto estiver em uma campanha em produção ou tiver OP do dia, a origem detalhada aparecerá aqui.',
        ),
      );
    }

    final unit = target!.unitLabel;
    final direct = target!.directQty ?? 0;
    final dependency = target!.dependencyQty ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (target!.hasCampaignTarget) ...[
          Row(
            children: [
              Expanded(
                child: Card.filled(
                  color: colorScheme.surfaceContainer,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isTablet ? 12 : 10,
                      vertical: isTablet ? 10 : 7,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'DEMANDA DIRETA',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          '$direct $unit',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: colorScheme.primary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Card.filled(
                  color: colorScheme.surfaceContainer,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isTablet ? 12 : 10,
                      vertical: isTablet ? 10 : 7,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'CESTAS / KITS',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          '$dependency $unit',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: dependency > 0
                                ? colorScheme.secondary
                                : colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: isTablet ? AppSpacing.sm : 6),
        ],
        Expanded(
          child: ListView.separated(
            itemCount: origins.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (context, idx) {
              final item = origins[idx];
              final isDep = item.isSubRecipeDependency;
              return Card.outlined(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.45,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: AppSpacing.borderRadiusSm,
                  side: BorderSide(
                    color: isDep
                        ? colorScheme.secondary.withValues(alpha: 0.5)
                        : colorScheme.outlineVariant,
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: isTablet ? 14 : 10,
                    vertical: isTablet ? 12 : 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isDep ? Icons.redeem_rounded : Icons.storefront_rounded,
                        size: isTablet ? 20 : 16,
                        color: isDep
                            ? colorScheme.secondary
                            : colorScheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.label,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                fontSize: isTablet ? 14 : 12,
                                color: colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isDep
                                  ? 'Sub-receita para montagem de cesta/kit'
                                  : 'Venda / encomenda direta do produto',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontSize: isTablet ? 11.5 : 10,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${item.quantityFormatted} ${item.unitLabel}',
                        textAlign: TextAlign.right,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                          fontSize: isTablet ? 15 : 13,
                          color: isDep
                              ? colorScheme.secondary
                              : colorScheme.primary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

final class _OrdersAndBatchesSectionBody extends StatelessWidget {
  final KioskProductionTargetModel? target;
  final ProductModel product;
  final bool isTablet;

  const _OrdersAndBatchesSectionBody({
    required this.target,
    required this.product,
    required this.isTablet,
  });

  static String _formatDate(DateTime? dt) {
    if (dt == null) return '--/--';
    return DateFormat('dd/MM HH:mm').format(dt.toLocal());
  }

  static (String, Color) _statusLabelAndColor(
    String status,
    ColorScheme scheme,
  ) {
    return switch (status) {
      'concluido' => ('CONCLUÍDA', AppTheme.successGreen),
      'em_processo' => ('EM PROCESSO', scheme.primary),
      'em_cura' => ('EM CURA', AppTheme.primaryBlue),
      _ => ('PLANEJADA', scheme.secondary),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final todayOrders = target?.todayOrders ?? const [];
    final completedOrders = target?.completedOrders ?? const [];
    final unit = target?.unitLabel ?? (product.isEgg ? 'ovos' : 'un');

    if (todayOrders.isEmpty && completedOrders.isEmpty) {
      return const Center(
        child: AppEmptyState(
          icon: Icons.history_rounded,
          title: 'Nenhuma OP ou lote concluído registrado',
          subtitle:
              'As Ordens de Produção do dia e os lotes encerrados no ERP para esta campanha serão listados aqui.',
        ),
      );
    }

    return ListView(
      children: [
        if (todayOrders.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              'ORDENS DE PRODUÇÃO DE HOJE (${todayOrders.length})',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
                color: colorScheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          for (final op in todayOrders) ...[
            Builder(
              builder: (context) {
                final (stLabel, stColor) = _statusLabelAndColor(
                  op.status,
                  colorScheme,
                );
                return Card.outlined(
                  margin: const EdgeInsets.only(bottom: 6),
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.45,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: AppSpacing.borderRadiusSm,
                    side: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isTablet ? 14 : 10,
                      vertical: isTablet ? 10 : 8,
                    ),
                    child: Row(
                      children: [
                        StatusBadge(label: stLabel, color: stColor, compact: true),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            op.finishedLotCode?.isNotEmpty == true
                                ? 'Lote ${op.finishedLotCode}'
                                : 'OP programada no ERP',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontSize: isTablet ? 13.5 : 12,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${op.actualQty} / ${op.plannedQty} $unit'
                          '${op.scrapQty > 0 ? ' • ${op.scrapQty} quebras' : ''}',
                          textAlign: TextAlign.right,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                            fontSize: isTablet ? 14 : 12,
                            color: colorScheme.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
          const SizedBox(height: AppSpacing.xs),
        ],
        if (completedOrders.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              'LOTES CONCLUÍDOS NA CAMPANHA (${completedOrders.length})',
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
                color: AppTheme.successGreen,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          for (final done in completedOrders)
            Card.filled(
              margin: const EdgeInsets.only(bottom: 6),
              color: colorScheme.surfaceContainer,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: isTablet ? 14 : 10,
                  vertical: isTablet ? 10 : 8,
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      size: 18,
                      color: AppTheme.successGreen,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            done.finishedLotCode?.isNotEmpty == true
                                ? 'Lote ${done.finishedLotCode}'
                                : 'OP Concluída',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontSize: isTablet ? 13.5 : 12,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          Text(
                            'Concluído em ${_formatDate(done.completedAt ?? done.startedAt)}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontSize: isTablet ? 11 : 9.5,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '+${done.actualQty} $unit'
                      '${done.scrapQty > 0 ? ' (${done.scrapQty} quebras)' : ''}',
                      textAlign: TextAlign.right,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                        fontSize: isTablet ? 14 : 12,
                        color: AppTheme.successGreen,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}
