import 'package:material_ui/material_ui.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_breakpoints.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_motion.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_spacing.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_theme.dart';
import 'package:gm_fabrica_monitoramento/src/core/widgets/status_badge.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/view_models/egg_count_view_model.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/views/egg_adjustment_view.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/views/first_box_adjust_dialog.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/views/product_production_detail_view.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/views/product_selector_view.dart';
import 'package:signals/signals_flutter.dart';

final class EggCountCard extends StatelessWidget {
  final EggCountViewModel viewModel;

  const EggCountCard({super.key, required this.viewModel});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isTablet = AppBreakpoints.isTabletKiosk(context);

    return LayoutBuilder(
      builder: (context, cardConstraints) {
        final hasBoundedHeight = cardConstraints.maxHeight.isFinite;
        final isTallCard = hasBoundedHeight && cardConstraints.maxHeight >= 460;
        final useLargeMetrics = isTablet || isTallCard;

        // Seção Hero da Caixa Atual: cada campo (Contador, Capacidade e Barra de Progresso)
        // possui seu próprio SignalBuilder (micro-state).
        final heroCurrentBoxSection = Column(
          mainAxisSize: hasBoundedHeight ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      // Micro-state 1: Apenas o número da caixa atual (com flash verde ao registrar ovo)
                      SignalBuilder(
                        builder: (context) {
                          final currentBox = viewModel.currentBoxCount.value;
                          final active = viewModel.hasActiveBatch.value;
                          final isFlashing = viewModel.isHitAnimating.value;
                          return SlidingCounterText(
                            value: currentBox,
                            style: theme.textTheme.displayLarge?.copyWith(
                              fontFamily: AppTheme.fontHeading,
                              fontWeight: FontWeight.w900,
                              fontSize: useLargeMetrics ? 148 : 96,
                              height: 1.0,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: isFlashing
                                  ? AppTheme.successGreen
                                  : (active
                                        ? colorScheme.primary
                                        : AppTheme.textMuted),
                            ),
                          );
                        },
                      ),
                      SizedBox(
                        width: useLargeMetrics ? AppSpacing.sm : AppSpacing.xs,
                      ),
                      // Micro-state 2: Capacidade alvo da caixa atual (mostra "/ 27" na 1ª caixa continuada e "/ 50" nas demais)
                      SignalBuilder(
                        builder: (context) {
                          final boxCap =
                              viewModel.currentBoxTargetCapacity.value;
                          final isCarryBox =
                              viewModel.isCompletingCarryOverBox.value;
                          return Text(
                            '/ $boxCap',
                            style: theme.textTheme.headlineSmall?.copyWith(
                              color: isCarryBox
                                  ? AppTheme.cocoaGold
                                  : AppTheme.textSecondary,
                              fontWeight: FontWeight.w700,
                              fontSize: useLargeMetrics ? 38 : 26,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Micro-state 2.5: Selo de confirmação do último ovo contado ou Alerta de Pulso Rápido
            SignalBuilder(
              builder: (context) {
                final text = viewModel.lastHitConfirmationText.value;
                if (text == null) {
                  return SizedBox(height: useLargeMetrics ? 8 : 4);
                }
                final isRapidWarn = viewModel.isRapidPulseWarning.value;
                final isVibrant =
                    viewModel.isRecentHitHighlight.value || isRapidWarn;
                final fgColor = isRapidWarn
                    ? AppTheme.warningAmber
                    : (viewModel.isRecentHitHighlight.value
                          ? AppTheme.successGreen
                          : AppTheme.textSecondary);
                final bgColor = isRapidWarn
                    ? AppTheme.warningAmber.withValues(alpha: 0.22)
                    : (viewModel.isRecentHitHighlight.value
                          ? AppTheme.successGreen.withValues(alpha: 0.20)
                          : colorScheme.surfaceContainerHighest.withValues(
                              alpha: 0.65,
                            ));
                final borderColor = isRapidWarn
                    ? AppTheme.warningAmber.withValues(alpha: 0.75)
                    : (viewModel.isRecentHitHighlight.value
                          ? AppTheme.successGreen.withValues(alpha: 0.65)
                          : colorScheme.outlineVariant);

                return Padding(
                  padding: EdgeInsets.only(
                    top: useLargeMetrics ? 6 : 3,
                    bottom: useLargeMetrics ? 6 : 3,
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: AnimatedContainer(
                        key: const ValueKey('egg_last_hit_confirmation_badge'),
                        duration: AppMotion.durationFast,
                        curve: AppMotion.easeOut,
                        padding: EdgeInsets.symmetric(
                          horizontal: useLargeMetrics ? 14 : 10,
                          vertical: useLargeMetrics ? 6 : 4,
                        ),
                        decoration: BoxDecoration(
                          color: bgColor,
                          borderRadius: AppSpacing.borderRadiusSm,
                          border: Border.all(
                            color: borderColor,
                            width: isVibrant ? 1.4 : 1.0,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isRapidWarn
                                  ? Icons.bolt_rounded
                                  : (viewModel.isRecentHitHighlight.value
                                        ? Icons.check_circle_rounded
                                        : Icons.history_rounded),
                              size: useLargeMetrics ? 16 : 13,
                              color: fgColor,
                            ),
                            SizedBox(width: useLargeMetrics ? 7 : 5),
                            Text(
                              text,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: useLargeMetrics ? 13.5 : 11,
                                fontWeight: isVibrant
                                    ? FontWeight.w900
                                    : FontWeight.w700,
                                letterSpacing: 0.3,
                                color: fgColor,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            // Micro-state 2.6: Faixa interativa da 1ª Caixa Continuada (permanece visível até fechar a 1ª caixa)
            SignalBuilder(
              builder: (context) {
                final isCarryBox =
                    viewModel.hasActiveBatch.value &&
                    viewModel.isCompletingCarryOverBox.value;
                if (!isCarryBox) {
                  return const SizedBox.shrink();
                }

                final carryUnits = viewModel.carryOverUnits.value;
                final fullCap = viewModel.defaultBoxCapacity.value > 0
                    ? viewModel.defaultBoxCapacity.value
                    : 50;
                final remFirst = viewModel.firstBoxTargetCapacity.value;

                return Padding(
                  padding: EdgeInsets.only(
                    top: useLargeMetrics ? 4 : 2,
                    bottom: useLargeMetrics ? 8 : 4,
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Card.outlined(
                        key: const ValueKey('carry_over_first_box_strip'),
                        margin: EdgeInsets.zero,
                        color: AppTheme.cocoaGold.withValues(alpha: 0.14),
                        shape: RoundedRectangleBorder(
                          borderRadius: AppSpacing.borderRadiusSm,
                          side: BorderSide(
                            color: AppTheme.cocoaGold.withValues(alpha: 0.70),
                            width: 1.2,
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: useLargeMetrics ? 10 : 8,
                            vertical: useLargeMetrics ? 5 : 3,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.inventory_2_rounded,
                                size: useLargeMetrics ? 16 : 13,
                                color: AppTheme.cocoaGold,
                              ),
                              SizedBox(width: useLargeMetrics ? 6 : 4),
                              Text(
                                '1ª caixa: +$carryUnits ant. (faltam $remFirst)',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: useLargeMetrics ? 13 : 10.5,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.cocoaGold,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              SizedBox(width: useLargeMetrics ? 8 : 6),
                              FilledButton.tonalIcon(
                                key: const ValueKey(
                                  'card_adjust_first_box_btn',
                                ),
                                style: FilledButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  minimumSize: Size(
                                    0,
                                    useLargeMetrics ? 32 : 26,
                                  ),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: useLargeMetrics ? 10 : 8,
                                    vertical: 2,
                                  ),
                                  backgroundColor:
                                      colorScheme.surfaceContainerHighest,
                                  foregroundColor: colorScheme.onSurface,
                                ),
                                onPressed: () => FirstBoxAdjustDialog.show(
                                  context,
                                  viewModel,
                                ),
                                icon: Icon(
                                  Icons.tune_rounded,
                                  size: useLargeMetrics ? 15 : 13,
                                ),
                                label: Text(
                                  'Ajustar',
                                  style: TextStyle(
                                    fontSize: useLargeMetrics ? 12 : 10.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              SizedBox(width: useLargeMetrics ? 6 : 4),
                              OutlinedButton(
                                key: const ValueKey('card_reset_first_box_btn'),
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  minimumSize: Size(
                                    0,
                                    useLargeMetrics ? 32 : 26,
                                  ),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: useLargeMetrics ? 10 : 8,
                                    vertical: 2,
                                  ),
                                  side: BorderSide(
                                    color: colorScheme.outlineVariant,
                                  ),
                                ),
                                onPressed: viewModel.resetFirstBoxToNormal,
                                child: Text(
                                  'Normal ($fullCap)',
                                  style: TextStyle(
                                    fontSize: useLargeMetrics ? 12 : 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: colorScheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            // Micro-state 3: Barra de progresso da caixa
            SignalBuilder(
              builder: (context) {
                final progress = viewModel.boxProgress.value;
                return SmoothProgressBar(
                  value: progress,
                  minHeight: useLargeMetrics ? 12 : 8,
                  progressColor: progress >= 1.0
                      ? AppTheme.successGreen
                      : colorScheme.primary,
                  backgroundColor: colorScheme.surfaceContainerHighest,
                  borderRadius: AppSpacing.borderRadiusXs,
                );
              },
            ),
          ],
        );

        final cardBody = Padding(
          padding: EdgeInsets.symmetric(
            horizontal: useLargeMetrics ? AppSpacing.lg : AppSpacing.md,
            vertical: useLargeMetrics ? AppSpacing.md : 10,
          ),
          child: Column(
            mainAxisSize:
                hasBoundedHeight ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // --- Micro-state: Alerta de Esteira Rodando Sem Lote Ativo ---
              SignalBuilder(
                builder: (context) {
                  final isConveyorAlert =
                      viewModel.isConveyorRunningWithoutBatch.value;
                  if (!isConveyorAlert) return const SizedBox.shrink();
                  return Padding(
                    padding: EdgeInsets.only(bottom: useLargeMetrics ? 8 : 4),
                    child: BreathingGlow(
                      isPulsing: true,
                      child: Card.filled(
                        color: colorScheme.errorContainer,
                        shape: RoundedRectangleBorder(
                          borderRadius: AppSpacing.borderRadiusMd,
                          side: BorderSide(color: colorScheme.error),
                        ),
                        child: InkWell(
                          borderRadius: AppSpacing.borderRadiusMd,
                          onTap: () => _showProductSelectorSheet(context),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal:
                                  useLargeMetrics ? AppSpacing.md : AppSpacing.sm,
                              vertical: useLargeMetrics ? 10 : 6,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.warning_amber_rounded,
                                  color: colorScheme.onErrorContainer,
                                  size: useLargeMetrics ? 22 : 18,
                                ),
                                const SizedBox(width: AppSpacing.xs),
                                Expanded(
                                  child: Text(
                                    'Esteira em movimento sem lote aberto! Toque para selecionar o produto.',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontSize: useLargeMetrics ? 13.5 : null,
                                      color: colorScheme.onErrorContainer,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),

              // --- Topo Super Clean: Produto + Status + Botão Encerrar Lote ---
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        // Micro-state: Nome do Produto (toque abre detalhamento quando há lote ativo)
                        Flexible(
                          child: SignalBuilder(
                            builder: (context) {
                              final prodName = viewModel.productName.value
                                  .toUpperCase();
                              final active = viewModel.hasActiveBatch.value;
                              final titleText = Text(
                                prodName,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontFamily: AppTheme.fontHeading,
                                  fontWeight: FontWeight.w900,
                                  fontSize: useLargeMetrics
                                      ? (active ? 22 : 18)
                                      : (active ? 16 : 14),
                                  letterSpacing: 0.4,
                                  color: active
                                      ? colorScheme.onSurface
                                      : AppTheme.textSecondary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              );
                              if (!active) return titleText;
                              return InkWell(
                                key: const ValueKey(
                                  'open_active_product_detail_title_btn',
                                ),
                                borderRadius: AppSpacing.borderRadiusXs,
                                onTap: () => _openActiveProductDetail(context),
                                child: titleText,
                              );
                            },
                          ),
                        ),
                        SizedBox(width: useLargeMetrics ? 10 : 8),
                        // Micro-state: StatusBadge do lote (ou selo dourado de Meta Batida!)
                        SignalBuilder(
                          builder: (context) {
                            final active = viewModel.hasActiveBatch.value;
                            final goalReached =
                                viewModel.isDailyTargetReached.value ||
                                viewModel.isProductTotalTargetReached.value;
                            if (active && goalReached) {
                              return InkWell(
                                key: const ValueKey('goal_reached_badge_btn'),
                                borderRadius: AppSpacing.borderRadiusSm,
                                onTap: viewModel.triggerGoalCelebration,
                                child: StatusBadge(
                                  label: '🏆 META BATIDA',
                                  color: AppTheme.cocoaGold,
                                  compact: !useLargeMetrics,
                                  subtle: false,
                                ),
                              );
                            }
                            return StatusBadge(
                              label: active ? 'LOTE ATIVO' : 'EM REPOUSO',
                              color: active
                                  ? AppTheme.successGreen
                                  : AppTheme.textMuted,
                              compact: !useLargeMetrics,
                              subtle: !active,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  // Micro-state: Botão Trocar Produto / Gerenciar Lote (só reconstrói quando `hasActiveBatch` muda)
                  SignalBuilder(
                    builder: (context) {
                      final hasBatch = viewModel.hasActiveBatch.value;
                      if (!hasBatch) return const SizedBox.shrink();
                      return Material(
                        color: useLargeMetrics
                            ? colorScheme.surfaceContainerHighest.withValues(
                                alpha: 0.65,
                              )
                            : Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: AppSpacing.borderRadiusSm,
                          side: useLargeMetrics
                              ? BorderSide(color: colorScheme.outlineVariant)
                              : BorderSide.none,
                        ),
                        child: InkWell(
                          key: const ValueKey('manage_active_batch_btn'),
                          borderRadius: AppSpacing.borderRadiusSm,
                          onTap: () => _showProductSelectorSheet(context),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: useLargeMetrics ? 14 : 10,
                              vertical: useLargeMetrics ? 10 : 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.swap_horiz_rounded,
                                  size: useLargeMetrics ? 18 : 14,
                                  color: useLargeMetrics
                                      ? colorScheme.primary
                                      : AppTheme.textMuted.withValues(
                                          alpha: 0.9,
                                        ),
                                ),
                                SizedBox(width: useLargeMetrics ? 6 : 4),
                                Text(
                                  'TROCAR / LOTE',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: useLargeMetrics ? 12.5 : 10.5,
                                    color: useLargeMetrics
                                        ? colorScheme.onSurface
                                        : AppTheme.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),

              SizedBox(height: useLargeMetrics ? 12 : 6),

              // --- 1º MAIS IMPORTANTE: Contagem Atual centralizada e limpa ---
              if (hasBoundedHeight)
                Expanded(child: heroCurrentBoxSection)
              else
                heroCurrentBoxSection,

              SizedBox(height: useLargeMetrics ? 14 : 8),

              // --- 2º MAIS IMPORTANTE: Total e Caixas Fechadas com Micro-States separados ---
              Container(
                padding: useLargeMetrics
                    ? const EdgeInsets.symmetric(
                        vertical: AppSpacing.sm,
                        horizontal: AppSpacing.sm,
                      )
                    : EdgeInsets.zero,
                decoration: useLargeMetrics
                    ? BoxDecoration(
                        color: colorScheme.surfaceContainerLow,
                        borderRadius: AppSpacing.borderRadiusMd,
                        border: Border.all(
                          color: colorScheme.outlineVariant.withValues(
                            alpha: 0.65,
                          ),
                        ),
                      )
                    : null,
                child: Row(
                  children: [
                    Expanded(
                      child: SignalBuilder(
                        builder: (context) {
                          return _StatItem(
                            label: 'TOTAL',
                            value: '${viewModel.dailyNetCount.value}',
                            color: colorScheme.primary,
                            isLarge: useLargeMetrics,
                          );
                        },
                      ),
                    ),
                    Container(
                      width: 1,
                      height: useLargeMetrics ? 42 : 28,
                      color: colorScheme.outlineVariant.withValues(alpha: 0.4),
                    ),
                    Expanded(
                      child: SignalBuilder(
                        builder: (context) {
                          return _StatItem(
                            label: 'CAIXAS FECHADAS',
                            value: '${viewModel.dailyCompletedBoxes.value}',
                            color: colorScheme.secondary,
                            isLarge: useLargeMetrics,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),

              // --- Micro-state: Progresso Total do Produto (Falta para finalizar, % e Feito / Total) ---
              SignalBuilder(
                builder: (context) {
                  final hasTarget = viewModel.hasProductTotalTarget.value;
                  if (!hasTarget) return const SizedBox.shrink();

                  final totalQty = viewModel.productTotalTargetQty.value;
                  final completedQty =
                      viewModel.productTotalCompletedQty.value;
                  final remainingQty =
                      viewModel.productTotalRemainingQty.value;
                  final percent = viewModel.productTotalPercent.value;
                  final progress = viewModel.productTotalProgress.value;
                  final isReached =
                      viewModel.isProductTotalTargetReached.value;
                  final unitLabel =
                      viewModel.activeProductTarget.value?.unitLabel ?? 'ovos';
                  final barColor = isReached
                      ? AppTheme.cocoaGold
                      : AppTheme.successGreen;

                  return Padding(
                    padding: EdgeInsets.only(top: useLargeMetrics ? 10 : 6),
                    child: InkWell(
                      key: const ValueKey('daily_goal_progress_bar_section'),
                      borderRadius: AppSpacing.borderRadiusMd,
                      onTap: () => _openActiveProductDetail(context),
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: useLargeMetrics
                              ? AppSpacing.sm
                              : AppSpacing.xs,
                          vertical: useLargeMetrics ? 8 : 6,
                        ),
                        decoration: BoxDecoration(
                          color: isReached
                              ? AppTheme.cocoaGold.withValues(alpha: 0.14)
                              : colorScheme.surfaceContainerLow,
                          borderRadius: AppSpacing.borderRadiusMd,
                          border: Border.all(
                            color: isReached
                                ? AppTheme.cocoaGold.withValues(alpha: 0.75)
                                : colorScheme.outlineVariant.withValues(
                                    alpha: 0.65,
                                  ),
                            width: isReached ? 1.4 : 1.0,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        isReached
                                            ? Icons.emoji_events_rounded
                                            : Icons.flag_rounded,
                                        size: useLargeMetrics ? 16 : 13,
                                        color: barColor,
                                      ),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          isReached
                                              ? 'CAMPANHA CONCLUÍDA • $percent%'
                                              : 'FALTA $remainingQty • $percent%',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w900,
                                                fontSize: useLargeMetrics
                                                    ? 12.5
                                                    : 10.5,
                                                color: isReached
                                                    ? AppTheme.cocoaGold
                                                    : colorScheme.onSurface,
                                                letterSpacing: 0.4,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '$completedQty / $totalQty $unitLabel',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w900,
                                            fontSize: useLargeMetrics ? 13 : 11,
                                            color: isReached
                                                ? AppTheme.cocoaGold
                                                : AppTheme.textSecondary,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                    const SizedBox(width: 2),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: useLargeMetrics ? 16 : 14,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            SizedBox(height: useLargeMetrics ? 6 : 4),
                            SmoothProgressBar(
                              value: progress,
                              minHeight: useLargeMetrics ? 8 : 6,
                              progressColor: barColor,
                              backgroundColor:
                                  colorScheme.surfaceContainerHighest,
                              borderRadius: AppSpacing.borderRadiusXs,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),

              SizedBox(height: useLargeMetrics ? 14 : 8),

              // --- Micro-state: Único Botão Operacional na Base (só reconstrói quando `hasActiveBatch` muda) ---
              SignalBuilder(
                builder: (context) {
                  final hasBatch = viewModel.hasActiveBatch.value;
                  final buttonHeight = useLargeMetrics
                      ? AppBreakpoints.minTouchTargetTablet
                      : 42.0;

                  if (!hasBatch) {
                    return PressableScale(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: Size.fromHeight(buttonHeight),
                          padding: EdgeInsets.symmetric(
                            vertical: useLargeMetrics ? 12 : 8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: AppSpacing.borderRadiusMd,
                          ),
                        ),
                        onPressed: () => _showProductSelectorSheet(context),
                        icon: Icon(
                          Icons.play_arrow_rounded,
                          size: useLargeMetrics ? 24 : 20,
                        ),
                        label: Text(
                          'INICIAR LOTE DE PRODUÇÃO',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: useLargeMetrics ? 15 : 13,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                    );
                  }
                  return PressableScale(
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        minimumSize: Size.fromHeight(buttonHeight),
                        padding: EdgeInsets.symmetric(
                          vertical: useLargeMetrics ? 12 : 8,
                        ),
                        backgroundColor: colorScheme.surfaceContainerHighest,
                        foregroundColor: colorScheme.onSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: AppSpacing.borderRadiusMd,
                          side: BorderSide(color: colorScheme.outlineVariant),
                        ),
                      ),
                      onPressed: () => _showDiscardSheet(context),
                      icon: Icon(
                        Icons.exposure_rounded,
                        size: useLargeMetrics ? 22 : 18,
                      ),
                      label: Text(
                        'AJUSTAR CONTAGEM / QUEBRA',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: useLargeMetrics ? 14.5 : 12.5,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        );

        // Micro-state da casca do Card: só reconstrói quando `isConveyorRunningWithoutBatch` ou `isHitAnimating` mudam,
        // mantendo `cardBody` intacto.
        return SignalBuilder(
          builder: (context) {
            final isConveyorAlert =
                viewModel.isConveyorRunningWithoutBatch.value;
            final isHitFlashing = viewModel.isHitAnimating.value;
            final Color cardColor;
            final Color borderColor;
            final double borderWidth;

            if (isConveyorAlert) {
              cardColor = colorScheme.errorContainer.withValues(alpha: 0.28);
              borderColor = colorScheme.error;
              borderWidth = 1.8;
            } else if (isHitFlashing) {
              cardColor = AppTheme.successGreen.withValues(alpha: 0.12);
              borderColor = AppTheme.successGreen;
              borderWidth = 2.2;
            } else {
              cardColor = colorScheme.surfaceContainer;
              borderColor = colorScheme.outlineVariant;
              borderWidth = 1.5;
            }

            return Card.outlined(
              color: cardColor,
              shape: RoundedRectangleBorder(
                borderRadius: AppSpacing.borderRadiusXl,
                side: BorderSide(
                  color: borderColor,
                  width: borderWidth,
                ),
              ),
              child: cardBody,
            );
          },
        );
      },
    );
  }

  void _openActiveProductDetail(BuildContext context) {
    final activeProduct = viewModel.activeBatch.value?.product;
    if (activeProduct == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ProductProductionDetailView(
          viewModel: viewModel,
          product: activeProduct,
        ),
      ),
    );
  }

  void _showProductSelectorSheet(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ProductSelectorView(viewModel: viewModel),
      ),
    );
  }

  void _showDiscardSheet(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => EggAdjustmentView(viewModel: viewModel),
      ),
    );
  }
}

final class _StatItem extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final bool isLarge;

  const _StatItem({
    required this.label,
    required this.value,
    required this.color,
    this.isLarge = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: AppTheme.textMuted,
            fontSize: isLarge ? 12 : 9.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
          ),
        ),
        SizedBox(height: isLarge ? 4 : 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: theme.textTheme.titleLarge?.copyWith(
              fontFamily: AppTheme.fontHeading,
              fontWeight: FontWeight.w900,
              fontSize: isLarge ? 32 : 22,
              height: 1.05,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
