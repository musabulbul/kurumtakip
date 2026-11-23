import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/theme_controller.dart';
import '../core/theme/app_tokens.dart';

/// Lets any user pick an accent colour and light/dark/system mode.
Future<void> showAppearanceSheet(BuildContext context) {
  final controller = Get.isRegistered<ThemeController>()
      ? Get.find<ThemeController>()
      : Get.put(ThemeController(), permanent: true);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => AppearancePanel(controller: controller),
  );
}

class AppearancePanel extends StatelessWidget {
  const AppearancePanel({super.key, required this.controller});
  final ThemeController controller;

  @override
  Widget build(BuildContext context) => Obx(() {
    final selected = controller.accentId.value;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        0,
        AppSpacing.xl,
        AppSpacing.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Görünüm', style: context.textStyles.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Seçiminiz bu hesapta, giriş yaptığınız her cihazda kullanılır.',
            style: context.textStyles.bodySmall,
          ),
          const SizedBox(height: AppSpacing.xl),
          Text('Tema rengi', style: context.textStyles.titleSmall),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.md,
            children: [
              for (final accent in themeAccents)
                Semantics(
                  button: true,
                  selected: accent.id == selected,
                  label: accent.name,
                  child: Tooltip(
                    message: accent.name,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => controller.choose(accent: accent.id),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: accent.color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: accent.id == selected
                                ? context.colors.onSurface
                                : Colors.transparent,
                            width: 3,
                          ),
                        ),
                        child: accent.id == selected
                            ? const Icon(Icons.check, color: Colors.white)
                            : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          Text('Mod', style: context.textStyles.titleSmall),
          const SizedBox(height: AppSpacing.md),
          SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(
                value: ThemeMode.light,
                icon: Icon(Icons.light_mode_outlined),
                label: Text('Açık'),
              ),
              ButtonSegment(
                value: ThemeMode.dark,
                icon: Icon(Icons.dark_mode_outlined),
                label: Text('Koyu'),
              ),
              ButtonSegment(
                value: ThemeMode.system,
                icon: Icon(Icons.brightness_auto_outlined),
                label: Text('Sistem'),
              ),
            ],
            selected: {controller.mode.value},
            onSelectionChanged: (v) => controller.choose(themeMode: v.first),
          ),
        ],
      ),
    );
  });
}
