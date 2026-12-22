import 'package:flutter/material.dart';

import 'controllers/buds_controller.dart';
import 'screens/device_home_screen.dart';
import 'theme/realme_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RealmeBudsT100App());
}

class RealmeBudsT100App extends StatefulWidget {
  const RealmeBudsT100App({super.key});

  @override
  State<RealmeBudsT100App> createState() => _RealmeBudsT100AppState();
}

class _RealmeBudsT100AppState extends State<RealmeBudsT100App> {
  late final BudsController _controller;

  @override
  void initState() {
    super.initState();
    _controller = BudsController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        return MaterialApp(
          title: 'realme Buds T100',
          debugShowCheckedModeBanner: false,
          theme: RealmeTheme.light(),
          darkTheme: RealmeTheme.dark(),
          themeMode: _controller.darkMode ? ThemeMode.dark : ThemeMode.light,
          builder: (context, child) {
            // Keep the realme Link mobile layout crisp and centered on wide PC / web screens.
            return Container(
              color: Theme.of(context).scaffoldBackgroundColor,
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: child ?? const SizedBox.shrink(),
              ),
            );
          },
          home: DeviceHomeScreen(controller: _controller),
        );
      },
    );
  }
}
