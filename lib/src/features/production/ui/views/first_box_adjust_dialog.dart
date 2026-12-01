import 'package:flutter/services.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_spacing.dart';
import 'package:gm_fabrica_monitoramento/src/core/themes/app_theme.dart';
import 'package:gm_fabrica_monitoramento/src/features/production/ui/view_models/egg_count_view_model.dart';
import 'package:material_ui/material_ui.dart';

/// Diálogo Material 3 para ajustar diretamente quantos ovos faltam para fechar a 1ª caixa
/// do lote ativo (ex: mudar `18` em `0 / 18`) ou restaurar a caixa padrão (`0 / 50`).
final class FirstBoxAdjustDialog extends StatefulWidget {
  final EggCountViewModel viewModel;

  const FirstBoxAdjustDialog({super.key, required this.viewModel});

  static Future<void> show(
    BuildContext context,
    EggCountViewModel viewModel,
  ) {
    return showDialog<void>(
      context: context,
      builder: (_) => FirstBoxAdjustDialog(viewModel: viewModel),
    );
  }

  @override
  State<FirstBoxAdjustDialog> createState() => _FirstBoxAdjustDialogState();
}

class _FirstBoxAdjustDialogState extends State<FirstBoxAdjustDialog> {
  late final int _boxCap;
  late int _selectedRemaining;
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    final rawCap = widget.viewModel.defaultBoxCapacity.value;
    _boxCap = rawCap > 1 ? rawCap : 50;
    _selectedRemaining = widget.viewModel.firstBoxTargetCapacity.value.clamp(
      1,
      _boxCap,
    );
    _controller = TextEditingController(text: _selectedRemaining.toString());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _updateRemaining(int nextValue) {
    final clamped = nextValue.clamp(1, _boxCap);
    setState(() {
      _selectedRemaining = clamped;
      final textVal = clamped.toString();
      if (_controller.text != textVal) {
        _controller.value = TextEditingValue(
          text: textVal,
          selection: TextSelection.collapsed(offset: textVal.length),
        );
      }
    });
  }

  Future<void> _confirmSave() async {
    final parsed = int.tryParse(_controller.text.trim()) ?? _selectedRemaining;
    final clamped = parsed.clamp(1, _boxCap);
    await widget.viewModel.setFirstBoxTargetEggs(clamped);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _resetToNormal() async {
    await widget.viewModel.resetFirstBoxToNormal();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final carryInBox = (_boxCap - _selectedRemaining).clamp(0, _boxCap - 1);
    final isNormalBox = carryInBox == 0;

    return AlertDialog(
      key: const ValueKey('first_box_adjust_dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      backgroundColor: colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: AppSpacing.borderRadiusLg,
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      title: Row(
        children: [
          const Icon(
            Icons.inventory_2_rounded,
            color: AppTheme.cocoaGold,
            size: 22,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              'Ajustar 1ª Caixa do Lote',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Informe quantos ovos faltam para fechar a 1ª caixa deste lote (capacidade padrão: $_boxCap un.):',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            Card.outlined(
              margin: EdgeInsets.zero,
              color: colorScheme.surfaceContainerHighest,
              shape: RoundedRectangleBorder(
                borderRadius: AppSpacing.borderRadiusMd,
                side: BorderSide(
                  color: AppTheme.cocoaGold.withValues(alpha: 0.6),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.sm,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton.filledTonal(
                          key: const ValueKey('first_box_dec_btn'),
                          tooltip: 'Diminuir ovos restantes na 1ª caixa',
                          onPressed: _selectedRemaining > 1
                              ? () => _updateRemaining(_selectedRemaining - 1)
                              : null,
                          icon: const Icon(Icons.remove_rounded),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        SizedBox(
                          width: 132,
                          child: TextField(
                            key: const ValueKey('first_box_target_input'),
                            controller: _controller,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            onChanged: (raw) {
                              final v = int.tryParse(raw.trim());
                              if (v != null && v >= 1) {
                                setState(() {
                                  _selectedRemaining = v.clamp(1, _boxCap);
                                });
                              }
                            },
                            onSubmitted: (_) => _confirmSave(),
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontFamily: AppTheme.fontHeading,
                              fontWeight: FontWeight.w900,
                              color: isNormalBox
                                  ? colorScheme.primary
                                  : AppTheme.cocoaGold,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                            decoration: InputDecoration(
                              labelText: 'Faltam na 1ª caixa',
                              suffixText: '/ $_boxCap',
                              isDense: true,
                              filled: true,
                              fillColor: colorScheme.surfaceContainer,
                              border: OutlineInputBorder(
                                borderRadius: AppSpacing.borderRadiusSm,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        IconButton.filledTonal(
                          key: const ValueKey('first_box_inc_btn'),
                          tooltip: 'Aumentar ovos restantes na 1ª caixa',
                          onPressed: _selectedRemaining < _boxCap
                              ? () => _updateRemaining(_selectedRemaining + 1)
                              : null,
                          icon: const Icon(Icons.add_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      isNormalBox
                          ? 'Caixa padrão do zero (0 / $_boxCap • sem sobra anterior)'
                          : '= $carryInBox un. já na caixa • 1ª caixa fecha em 0 / $_selectedRemaining',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: isNormalBox
                            ? colorScheme.onSurfaceVariant
                            : AppTheme.cocoaGold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '• O TOTAL e a Meta do dia continuam contando apenas os ovos produzidos hoje.\n• Após fechar a 1ª caixa, as próximas voltam automaticamente para 0 / $_boxCap.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        OutlinedButton(
          key: const ValueKey('first_box_reset_normal_btn'),
          onPressed: _resetToNormal,
          child: Text(
            'Voltar ao Normal ($_boxCap)',
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        FilledButton.icon(
          key: const ValueKey('first_box_confirm_btn'),
          onPressed: _confirmSave,
          icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
          label: Text(
            'Salvar (0 / $_selectedRemaining)',
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
