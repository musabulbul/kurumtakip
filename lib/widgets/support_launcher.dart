import 'package:flutter/material.dart';

/// Installed above the navigator so pushed screens retain access to help.
class SupportLauncher extends StatelessWidget {
  const SupportLauncher({super.key, required this.child, required this.onOpen});
  final Widget child;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) => Overlay.wrap(
    child: Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(
          left: 16,
          bottom:
              MediaQuery.of(context).viewInsets.bottom +
              MediaQuery.of(context).padding.bottom +
              76,
          child: Semantics(
            button: true,
            label: 'Destek ve kurulum',
            child: FloatingActionButton.small(
              heroTag: null,
              tooltip: 'Destek ve kurulum',
              onPressed: onOpen,
              child: const Icon(Icons.support_agent_outlined),
            ),
          ),
        ),
      ],
    ),
  );
}
