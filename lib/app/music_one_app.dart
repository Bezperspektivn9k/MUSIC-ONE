import 'package:material_ui/material_ui.dart';

import '../app/design_system/music_one_theme.dart';
import '../features/home/music_home_page.dart';

class MusicOneApp extends StatelessWidget {
  const MusicOneApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'MUSIC ONE',
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('en'), Locale('ru')],
    theme: MusicOneTheme.dark,
    home: const MusicHomePage(),
  );
}
