import 'package:material_ui/material_ui.dart';

import '../app/strings.dart';
import 'pages/convert_page.dart';
import 'pages/formats_page.dart';
import 'pages/history_page.dart';
import 'pages/settings_page.dart';

/// Responsive frame: navigation rail on wide screens, bottom bar on phones.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  var _index = 0;

  static const _pages = [ConvertPage(), HistoryPage(), FormatsPage(), SettingsPage()];

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final destinations = [
      (Icons.swap_horiz_rounded, Icons.swap_horiz_rounded, s.navConvert),
      (Icons.history_outlined, Icons.history, s.navHistory),
      (Icons.category_outlined, Icons.category, s.navFormats),
      (Icons.settings_outlined, Icons.settings, s.navSettings),
    ];
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final body = IndexedStack(index: _index, children: _pages);

    if (!wide) {
      return Scaffold(
        body: SafeArea(bottom: false, child: body),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() => _index = i),
          destinations: [
            for (final (icon, selected, label) in destinations)
              NavigationDestination(icon: Icon(icon), selectedIcon: Icon(selected), label: label),
          ],
        ),
      );
    }
    return Scaffold(
      body: Row(children: [
        NavigationRail(
          selectedIndex: _index,
          onDestinationSelected: (i) => setState(() => _index = i),
          minWidth: 88,
          leading: const Padding(padding: EdgeInsets.only(top: 12, bottom: 20), child: AppLogo(size: 44)),
          destinations: [
            for (final (icon, selected, label) in destinations)
              NavigationRailDestination(icon: Icon(icon), selectedIcon: Icon(selected), label: Text(label)),
          ],
        ),
        VerticalDivider(width: 1, color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5)),
        Expanded(child: body),
      ]),
    );
  }
}

class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.3),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF4F7BE0), Color(0xFF7B4FD6)],
        ),
        boxShadow: [
          BoxShadow(color: const Color(0xFF4F7BE0).withValues(alpha: 0.35), blurRadius: 12, offset: const Offset(0, 4)),
        ],
      ),
      child: Icon(Icons.sync_alt_rounded, color: Colors.white, size: size * 0.55),
    );
  }
}

/// Centered, width-limited scrolling page with a title.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.title, this.subtitle, this.trailing, required this.children});

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: ListView(
          padding: EdgeInsets.fromLTRB(narrow ? 16 : 32, narrow ? 16 : 28, narrow ? 16 : 32, 32),
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title,
                      style: (narrow ? text.headlineSmall : text.headlineMedium)?.copyWith(fontWeight: FontWeight.w800)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 6),
                    Text(subtitle!, style: text.bodyLarge?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ],
                ]),
              ),
              ?trailing,
            ]),
            SizedBox(height: narrow ? 16 : 24),
            ...children,
          ],
        ),
      ),
    );
  }
}
