import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'providers/app_state.dart';
import 'theme/app_theme.dart';
import 'screens/login_screen.dart';
import 'screens/home_screen.dart';
import 'services/app_lock_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // If App Lock (Kiosk Mode) is active, immediately enter immersive full-screen mode
  try {
    final isLocked = await AppLockService.isAppLockEnabled();
    if (isLocked) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  } catch (_) {}

  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState(),
      child: const JayPharmaApp(),
    ),
  );
}

class JayPharmaApp extends StatefulWidget {
  const JayPharmaApp({super.key});

  @override
  State<JayPharmaApp> createState() => _JayPharmaAppState();
}

class _JayPharmaAppState extends State<JayPharmaApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (mounted) {
      context.read<AppState>().userInteracted();
    }
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      context.read<AppState>().checkInactivityTimeout();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<AppState>(
      builder: (context, appState, child) {
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => appState.userInteracted(),
          onPointerMove: (_) => appState.userInteracted(),
          onPointerSignal: (_) => appState.userInteracted(),
          child: MaterialApp(
            navigatorKey: appState.navigatorKey,
            title: 'Jay Pharma',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme(),
            home: appState.isLoggedIn ? const HomeScreen() : const LoginScreen(),
          ),
        );
      },
    );
  }
}
