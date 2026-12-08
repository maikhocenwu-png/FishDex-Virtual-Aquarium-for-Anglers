import 'package:material_ui/material_ui.dart';

import 'screens/auth_screens.dart';
import 'ui/night.dart';
import 'ui/theme.dart';

class FishDexApp extends StatelessWidget {
  const FishDexApp({super.key, this.home = const SignInScreen()});

  final Widget home;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FishDex',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      // Night mode covers every screen, dialog and sheet.
      builder: (context, child) => NightFilter(child: child!),
      home: home,
    );
  }
}
