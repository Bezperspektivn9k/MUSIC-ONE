import 'package:material_ui/material_ui.dart';

/// Responsive primary navigation shared by desktop and mobile layouts.
class MusicDesktopSidebar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  const MusicDesktopSidebar({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: 248,
    color: const Color(0xFF121318),
    child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 24),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 4, 20, 34),
            child: Row(
              children: [
                _BrandMark(),
                SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('MUSIC ONE', style: TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w900, letterSpacing: .5,
                    )),
                    SizedBox(height: 3),
                    Text('YOUR SOUND. YOUR WORLD.', style: TextStyle(
                      fontSize: 8, color: Color(0xFF9297A1), letterSpacing: 1.2,
                    )),
                  ],
                ),
              ],
            ),
          ),
          const _SectionLabel('ОТКРЫВАЙ'),
          _NavigationItem(index: 0, selectedIndex: selectedIndex, icon: Icons.explore_rounded, label: 'Главная', onSelect: onSelect),
          _NavigationItem(index: 1, selectedIndex: selectedIndex, icon: Icons.search_rounded, label: 'Поиск', onSelect: onSelect),
          _NavigationItem(index: 5, selectedIndex: selectedIndex, icon: Icons.radio_rounded, label: 'Радио', onSelect: onSelect),
          const SizedBox(height: 24),
          const _SectionLabel('ТВОЯ МУЗЫКА'),
          _NavigationItem(index: 2, selectedIndex: selectedIndex, icon: Icons.library_music_rounded, label: 'Коллекция', onSelect: onSelect),
          const Spacer(),
          _NavigationItem(index: 3, selectedIndex: selectedIndex, icon: Icons.account_circle_outlined, label: 'Профиль', onSelect: onSelect),
          _NavigationItem(index: 4, selectedIndex: selectedIndex, icon: Icons.tune_rounded, label: 'Настройки', onSelect: onSelect),
          const SizedBox(height: 22),
        ],
      ),
    ),
  );
}

class MusicMobileNavigation extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;

  const MusicMobileNavigation({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      color: Color(0xFF15171C),
      border: Border(top: BorderSide(color: Color(0xFF30343C))),
    ),
    padding: const EdgeInsets.fromLTRB(8, 7, 8, 5),
    child: SafeArea(
      top: false,
      child: Row(
        children: [
          _MobileNavigationItem(index: 0, selectedIndex: selectedIndex, icon: Icons.explore_rounded, label: 'Главная', onSelect: onSelect),
          _MobileNavigationItem(index: 1, selectedIndex: selectedIndex, icon: Icons.search_rounded, label: 'Поиск', onSelect: onSelect),
          _MobileNavigationItem(index: 2, selectedIndex: selectedIndex, icon: Icons.library_music_rounded, label: 'Моё', onSelect: onSelect),
          _MobileNavigationItem(index: 5, selectedIndex: selectedIndex, icon: Icons.radio_rounded, label: 'Радио', onSelect: onSelect),
          _MobileNavigationItem(index: 3, selectedIndex: selectedIndex, icon: Icons.person_outline_rounded, label: 'Профиль', onSelect: onSelect),
        ],
      ),
    ),
  );
}

class _BrandMark extends StatelessWidget {
  const _BrandMark();

  @override
  Widget build(BuildContext context) => Container(
    width: 38,
    height: 38,
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFFF986B), Color(0xFFFF5D36)],
      ),
      borderRadius: BorderRadius.circular(13),
    ),
    child: const Icon(Icons.graphic_eq_rounded, color: Color(0xFF21120C), size: 24),
  );
}

class _SectionLabel extends StatelessWidget {
  final String label;
  const _SectionLabel(this.label);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 0, 16, 9),
    child: Text(label, style: const TextStyle(
      color: Color(0xFF777D88),
      fontSize: 9,
      fontWeight: FontWeight.w800,
      letterSpacing: 1.4,
    )),
  );
}

class _NavigationItem extends StatelessWidget {
  final int index;
  final int selectedIndex;
  final IconData icon;
  final String label;
  final ValueChanged<int> onSelect;

  const _NavigationItem({
    required this.index,
    required this.selectedIndex,
    required this.icon,
    required this.label,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final active = selectedIndex == index;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Material(
        color: active ? const Color(0xFFFF6B35).withValues(alpha: .13) : Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: () => onSelect(index),
          borderRadius: BorderRadius.circular(13),
          child: SizedBox(
            height: 47,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: active ? const Color(0xFFFF8B60) : const Color(0xFF9A9DA5)),
                  const SizedBox(width: 13),
                  Expanded(child: Text(label, style: TextStyle(
                    color: active ? const Color(0xFFF5F3EF) : const Color(0xFFB9BBC2),
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  ))),
                  if (active) Container(
                    width: 5, height: 5,
                    decoration: const BoxDecoration(color: Color(0xFFFF6B35), shape: BoxShape.circle),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileNavigationItem extends StatelessWidget {
  final int index;
  final int selectedIndex;
  final IconData icon;
  final String label;
  final ValueChanged<int> onSelect;

  const _MobileNavigationItem({
    required this.index,
    required this.selectedIndex,
    required this.icon,
    required this.label,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final active = selectedIndex == index;
    return Expanded(
      child: InkWell(
        onTap: () => onSelect(index),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 21, color: active ? const Color(0xFFFF8B60) : const Color(0xFF8E929B)),
              const SizedBox(height: 4),
              Text(label, maxLines: 1, style: TextStyle(
                fontSize: 9,
                fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                color: active ? const Color(0xFFFF8B60) : const Color(0xFF969AA3),
              )),
            ],
          ),
        ),
      ),
    );
  }
}
