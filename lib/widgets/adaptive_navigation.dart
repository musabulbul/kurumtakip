import 'package:flutter/material.dart';
import 'package:kurum_takip/utils/org_terms.dart';

/// Keeps navigation reachable on phones and frees vertical space on larger screens.
class AdaptiveNavigation extends StatelessWidget {
  const AdaptiveNavigation({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.child,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Widget child;

  static List<String> get labels => ['Takvim', Terms.many, 'Raporlar'];
  static const icons = [
    Icons.calendar_month_outlined,
    Icons.manage_search_outlined,
    Icons.bar_chart_outlined,
  ];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >= 760 && constraints.maxHeight >= 480;
        if (!wide) {
          return Scaffold(
            body: child,
            bottomNavigationBar: NavigationBar(
              selectedIndex: selectedIndex,
              onDestinationSelected: onSelected,
              destinations: List.generate(
                3,
                (i) => NavigationDestination(
                  icon: Icon(icons[i]),
                  label: i == 0 ? 'Takvim' : labels[i],
                ),
              ),
            ),
          );
        }
        final extended = constraints.maxWidth >= 1200;
        return Scaffold(
          body: SafeArea(
            child: Row(
              children: [
                NavigationRail(
                  extended: extended,
                  minExtendedWidth: 200,
                  selectedIndex: selectedIndex,
                  onDestinationSelected: onSelected,
                  labelType: extended
                      ? NavigationRailLabelType.none
                      : NavigationRailLabelType.all,
                  leading: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 16,
                      horizontal: 12,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.business_rounded,
                          color: Theme.of(context).colorScheme.primary,
                          size: 30,
                        ),
                        if (extended) ...[
                          const SizedBox(width: 12),
                          const Text(
                            'MEBS',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 2,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  destinations: List.generate(
                    3,
                    (i) => NavigationRailDestination(
                      icon: Icon(icons[i]),
                      label: Text(i == 0 && !extended ? 'Takvim' : labels[i]),
                    ),
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: child),
              ],
            ),
          ),
        );
      },
    );
  }
}
