import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../navigation/music_navigation.dart';

/// Responsive application frame shared by the desktop and mobile experiences.
/// Feature state and playback remain owned by the home coordinator.
class MusicOneShell extends StatelessWidget {
  final int selectedIndex;
  final String pageTitle;
  final String displayName;
  final double uiScale;
  final ValueChanged<int> onSelect;
  final Widget child;
  final Widget miniPlayer;

  const MusicOneShell({
    super.key,
    required this.selectedIndex,
    required this.pageTitle,
    required this.displayName,
    required this.uiScale,
    required this.onSelect,
    required this.child,
    required this.miniPlayer,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = defaultTargetPlatform != TargetPlatform.android &&
            constraints.maxWidth >= 820;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(uiScale),
          ),
          child: Scaffold(
            backgroundColor: const Color(0xFF101014),
            body: SafeArea(
              child: Row(
                children: [
                  if (desktop)
                    MusicDesktopSidebar(
                      selectedIndex: selectedIndex,
                      onSelect: onSelect,
                    ),
                  Expanded(
                    child: Column(
                      children: [
                        _ShellHeader(
                          desktop: desktop,
                          pageTitle: pageTitle,
                          displayName: displayName,
                          onOpenSettings: () => onSelect(4),
                          onOpenProfile: () => onSelect(3),
                        ),
                        Expanded(child: ClipRect(child: child)),
                        if (desktop) miniPlayer,
                      ],
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: desktop
                ? null
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      miniPlayer,
                      MusicMobileNavigation(
                        selectedIndex: selectedIndex,
                        onSelect: onSelect,
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

class _ShellHeader extends StatelessWidget {
  final bool desktop;
  final String pageTitle;
  final String displayName;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenProfile;

  const _ShellHeader({
    required this.desktop,
    required this.pageTitle,
    required this.displayName,
    required this.onOpenSettings,
    required this.onOpenProfile,
  });

  @override
  Widget build(BuildContext context) {
    final initial = displayName.trim().isEmpty
        ? 'M'
        : displayName.trim().characters.first.toUpperCase();

    return Container(
      height: desktop ? 76 : 66,
      padding: EdgeInsets.symmetric(horizontal: desktop ? 34 : 18),
      decoration: const BoxDecoration(
        color: Color(0xFF101014),
        border: Border(
          bottom: BorderSide(color: Color(0xFF292D35)),
        ),
      ),
      child: Row(
        children: [
          if (!desktop) ...[
            Container(
              width: 29,
              height: 29,
              decoration: BoxDecoration(
                color: const Color(0xFFFF6B35),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Icon(
                Icons.equalizer_rounded,
                color: Color(0xFF171717),
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pageTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: desktop ? 21 : 18,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -.6,
                  ),
                ),
                const SizedBox(height: 3),
                const Text(
                  'МУЗЫКА ДЛЯ ТЕБЯ',
                  style: TextStyle(
                    color: Color(0xFF858B95),
                    fontSize: 8,
                    letterSpacing: 1.8,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          if (!desktop)
            IconButton(
              onPressed: onOpenSettings,
              icon: const Icon(
                Icons.tune_rounded,
                color: Color(0xFFB8BEC8),
              ),
            ),
          IconButton(
            tooltip: 'Открыть профиль',
            onPressed: onOpenProfile,
            icon: CircleAvatar(
              radius: 15,
              backgroundColor: const Color(0xFFFF6B35),
              child: Text(
                initial,
                style: const TextStyle(
                  color: Color(0xFF171717),
                  fontWeight: FontWeight.w900,
                  fontSize: 11,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
