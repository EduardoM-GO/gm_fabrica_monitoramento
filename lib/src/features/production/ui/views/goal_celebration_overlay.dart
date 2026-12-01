import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_breakpoints.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_motion.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_spacing.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_theme.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/view_models/egg_count_view_model.dart';
import 'package:signals/signals_flutter.dart';

/// Overlay / Modal festivo de alta visibilidade exibido quando a equipe de produção
/// atinge 100% da Meta do Dia (Ordem de Produção).
/// Possui partículas de confete animadas, troféu pulsante e fechamento automático ou ao toque.
final class GoalCelebrationOverlay extends StatelessWidget {
  final EggCountViewModel viewModel;

  const GoalCelebrationOverlay({super.key, required this.viewModel});

  @override
  Widget build(BuildContext context) {
    return SignalBuilder(
      builder: (context) {
        final isCelebrating = viewModel.isCelebratingGoal.value;
        if (!isCelebrating) return const SizedBox.shrink();
        return _ActiveGoalCelebrationModal(viewModel: viewModel);
      },
    );
  }
}

final class _ActiveGoalCelebrationModal extends StatefulWidget {
  final EggCountViewModel viewModel;

  const _ActiveGoalCelebrationModal({required this.viewModel});

  @override
  State<_ActiveGoalCelebrationModal> createState() =>
      _ActiveGoalCelebrationModalState();
}

class _ActiveGoalCelebrationModalState extends State<_ActiveGoalCelebrationModal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _confettiController;
  late final List<_ConfettiParticle> _particles;

  @override
  void initState() {
    super.initState();
    _confettiController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();

    final rng = math.Random(42);
    const palette = <Color>[
      AppTheme.cocoaGold,
      AppTheme.successGreen,
      Color(0xFFFFD54F),
      Color(0xFF4DD0E1),
      Color(0xFFFF8A65),
      Color(0xFFBA68C8),
    ];

    _particles = List.generate(48, (index) {
      return _ConfettiParticle(
        xFactor: rng.nextDouble(),
        speedFactor: 0.55 + rng.nextDouble() * 0.75,
        phaseOffset: rng.nextDouble(),
        swayAmplitude: 12.0 + rng.nextDouble() * 24.0,
        size: 7.0 + rng.nextDouble() * 7.0,
        rotationSpeed: (rng.nextDouble() - 0.5) * 8.0,
        color: palette[index % palette.length],
        isCircle: index % 3 == 0,
      );
    });
  }

  @override
  void dispose() {
    _confettiController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isTablet = AppBreakpoints.isTabletKiosk(context);

    return SignalBuilder(
      builder: (context) {
        final isCampaignMode =
            widget.viewModel.isCelebratingCampaignTotal.value;
        final target = isCampaignMode
            ? widget.viewModel.productTotalTargetQty.value
            : widget.viewModel.dailyTargetEggs.value;
        final produced = isCampaignMode
            ? widget.viewModel.productTotalCompletedQty.value
            : widget.viewModel.activeProductTodayNetCount.value;
        final boxes = widget.viewModel.dailyCompletedBoxes.value;
        final prodName = widget.viewModel.productName.value;
        final campaignName =
            widget.viewModel.activeProductTarget.value?.campaignName;
        final lotCode =
            widget.viewModel.activeProductionOrder.value?.finishedLotCode;

        return Positioned.fill(
          child: GestureDetector(
            key: const ValueKey('goal_celebration_overlay'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.viewModel.dismissGoalCelebration,
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.76),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Camada de Confetes Animados em 60fps
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: _confettiController,
                        builder: (context, _) {
                          return CustomPaint(
                            painter: _ConfettiPainter(
                              progress: _confettiController.value,
                              particles: _particles,
                            ),
                          );
                        },
                      ),
                    ),
                  ),

                  // Card Central de Parabéns (M3 Tonal + Borda Dourada)
                  Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isTablet ? 580 : 460,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: BreathingGlow(
                          isPulsing: true,
                          child: Card.outlined(
                            color: colorScheme.surfaceContainerHigh,
                            shape: RoundedRectangleBorder(
                              borderRadius: AppSpacing.borderRadiusXl,
                              side: const BorderSide(
                                color: AppTheme.cocoaGold,
                                width: 2.5,
                              ),
                            ),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: isTablet
                                    ? AppSpacing.xl
                                    : AppSpacing.lg,
                                vertical: isTablet
                                    ? AppSpacing.lg
                                    : AppSpacing.md,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Ícone de Troféu em Destaque
                                  Container(
                                    width: isTablet ? 84 : 64,
                                    height: isTablet ? 84 : 64,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: AppTheme.cocoaGold.withValues(
                                        alpha: 0.20,
                                      ),
                                      border: Border.all(
                                        color: AppTheme.cocoaGold,
                                        width: 2,
                                      ),
                                    ),
                                    child: Icon(
                                      Icons.emoji_events_rounded,
                                      size: isTablet ? 48 : 36,
                                      color: AppTheme.cocoaGold,
                                    ),
                                  ),
                                  SizedBox(
                                    height: isTablet
                                        ? AppSpacing.md
                                        : AppSpacing.sm,
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.successGreen.withValues(
                                        alpha: 0.22,
                                      ),
                                      borderRadius: AppSpacing.borderRadiusSm,
                                      border: Border.all(
                                        color: AppTheme.successGreen,
                                      ),
                                    ),
                                    child: Text(
                                      isCampaignMode
                                          ? '100% DA CAMPANHA CONCLUÍDA!'
                                          : '100% DA META CONCLUÍDA!',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: AppTheme.successGreen,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 0.8,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  ),
                                  const SizedBox(height: AppSpacing.xs),
                                  Text(
                                    'PARABÉNS, EQUIPE!',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.headlineMedium
                                        ?.copyWith(
                                          fontFamily: AppTheme.fontHeading,
                                          fontWeight: FontWeight.w900,
                                          fontSize: isTablet ? 32 : 24,
                                          color: colorScheme.onSurface,
                                          letterSpacing: 0.5,
                                        ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    isCampaignMode
                                        ? 'Vocês finalizaram toda a meta deste produto${campaignName != null && campaignName.isNotEmpty ? ' na campanha $campaignName' : ''}!'
                                        : 'Vocês bateram a meta de produção de hoje com excelência!',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                      fontSize: isTablet ? 15 : 13,
                                    ),
                                  ),
                                  SizedBox(
                                    height: isTablet
                                        ? AppSpacing.md
                                        : AppSpacing.sm,
                                  ),

                                  // Resumo da Meta Atingida
                                  Container(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: isTablet
                                          ? AppSpacing.md
                                          : AppSpacing.sm,
                                      vertical: isTablet ? 14 : 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          colorScheme.surfaceContainerHighest,
                                      borderRadius: AppSpacing.borderRadiusMd,
                                      border: Border.all(
                                        color: AppTheme.cocoaGold.withValues(
                                          alpha: 0.55,
                                        ),
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        Text(
                                          prodName.toUpperCase(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w900,
                                                color: AppTheme.cocoaGold,
                                              ),
                                        ),
                                        if (lotCode != null &&
                                            lotCode.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            'OP / Lote: $lotCode',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                          ),
                                        ],
                                        const SizedBox(height: 8),
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceEvenly,
                                          children: [
                                            _CelebrationMetric(
                                              label: 'PRODUZIDOS',
                                              value: '$produced / $target ovos',
                                              color: AppTheme.successGreen,
                                              isTablet: isTablet,
                                            ),
                                            Container(
                                              width: 1,
                                              height: 32,
                                              color: colorScheme.outlineVariant,
                                            ),
                                            _CelebrationMetric(
                                              label: 'CAIXAS FECHADAS',
                                              value: '$boxes cx',
                                              color: AppTheme.cocoaGold,
                                              isTablet: isTablet,
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),

                                  SizedBox(
                                    height: isTablet
                                        ? AppSpacing.md
                                        : AppSpacing.sm,
                                  ),
                                  FilledButton.icon(
                                    key: const ValueKey(
                                      'dismiss_goal_celebration_btn',
                                    ),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: AppTheme.cocoaGold,
                                      foregroundColor: Colors.black,
                                      minimumSize: Size.fromHeight(
                                        isTablet ? 48 : 42,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: AppSpacing.borderRadiusMd,
                                      ),
                                    ),
                                    onPressed:
                                        widget.viewModel.dismissGoalCelebration,
                                    icon: const Icon(
                                      Icons.celebration_rounded,
                                      size: 20,
                                    ),
                                    label: Text(
                                      'CONTINUAR PRODUÇÃO',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: isTablet ? 14.5 : 13,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

final class _CelebrationMetric extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final bool isTablet;

  const _CelebrationMetric({
    required this.label,
    required this.value,
    required this.color,
    required this.isTablet,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: AppTheme.textMuted,
            fontSize: isTablet ? 11 : 9.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            fontFamily: AppTheme.fontHeading,
            fontWeight: FontWeight.w900,
            fontSize: isTablet ? 20 : 16,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

final class _ConfettiParticle {
  final double xFactor;
  final double speedFactor;
  final double phaseOffset;
  final double swayAmplitude;
  final double size;
  final double rotationSpeed;
  final Color color;
  final bool isCircle;

  const _ConfettiParticle({
    required this.xFactor,
    required this.speedFactor,
    required this.phaseOffset,
    required this.swayAmplitude,
    required this.size,
    required this.rotationSpeed,
    required this.color,
    required this.isCircle,
  });
}

final class _ConfettiPainter extends CustomPainter {
  final double progress;
  final List<_ConfettiParticle> particles;

  const _ConfettiPainter({
    required this.progress,
    required this.particles,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;

    for (final p in particles) {
      final t = (progress * p.speedFactor + p.phaseOffset) % 1.0;
      final y = t * (size.height + 40) - 20;
      final sway = math.sin((t * math.pi * 4) + p.phaseOffset * 6) * p.swayAmplitude;
      final x = (p.xFactor * size.width) + sway;

      paint.color = p.color.withValues(alpha: (1.0 - t * 0.35).clamp(0.2, 1.0));

      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(t * p.rotationSpeed * math.pi);

      if (p.isCircle) {
        canvas.drawCircle(Offset.zero, p.size * 0.5, paint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset.zero,
              width: p.size,
              height: p.size * 0.55,
            ),
            const Radius.circular(2),
          ),
          paint,
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
