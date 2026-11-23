import 'package:flutter/material.dart';

/// The Mebs brand mark from assets/icons/icon.png with rounded corners.
class MebsLogo extends StatelessWidget {
  const MebsLogo({super.key, this.size = 36});
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.24),
    child: Image.asset(
      'assets/icons/icon.png',
      width: size,
      height: size,
      fit: BoxFit.cover,
      semanticLabel: 'Mebs logosu',
      filterQuality: FilterQuality.medium,
    ),
  );
}
