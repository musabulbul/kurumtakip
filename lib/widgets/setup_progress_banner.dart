import 'package:flutter/material.dart';

/// Steps the backend records; "channels" and the final check are not counted.
const _recordedSteps = ['profile', 'hours', 'services', 'team'];

/// (done, total) from the organization's `onboarding` field.
(int, int) setupProgressOf(Object? onboarding) {
  final steps = onboarding is Map ? onboarding['completedSteps'] : null;
  final done = steps is List ? _recordedSteps.where(steps.contains).length : 0;
  return (done, _recordedSteps.length + 1); // +1: the final "complete" step
}

/// Home-page reminder for managers who left setup half way.
class SetupProgressBanner extends StatelessWidget {
  const SetupProgressBanner({
    super.key,
    required this.onboarding,
    required this.onContinue,
    required this.onHide,
  });
  final Object? onboarding;
  final VoidCallback onContinue, onHide;

  @override
  Widget build(BuildContext context) {
    final (done, total) = setupProgressOf(onboarding);
    final left = total - done;
    final percent = (done * 100 / total).round();
    final scheme = Theme.of(context).colorScheme;
    // Strong brand colour with its paired "on" colour, so the text stays
    // readable in light and dark themes and any user accent colour.
    return Material(
      color: scheme.primary,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
          child: Row(
            children: [
              SizedBox(
                width: 36,
                height: 36,
                child: CircularProgressIndicator(
                  value: done / total,
                  color: scheme.onPrimary,
                  backgroundColor: scheme.onPrimary.withValues(alpha: 0.3),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  style: TextStyle(
                    color: scheme.onPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                  done == 0
                      ? 'Kurulumu 5 dakikada bitirin, uygulamayı tam verimle kullanın.'
                      : 'Kurulumunuz %$percent tamam · $left adım kaldı. Az kaldı!',
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: scheme.onPrimary,
                  foregroundColor: scheme.primary,
                ),
                onPressed: onContinue,
                child: const Text('Devam et'),
              ),
              IconButton(
                color: scheme.onPrimary,
                tooltip: 'Şimdilik gizle',
                onPressed: onHide,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
