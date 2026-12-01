import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:jaypharma/main.dart';
import 'package:jaypharma/models/app_user.dart';
import 'package:jaypharma/providers/app_state.dart';
import 'package:jaypharma/screens/login_screen.dart';

void main() {
  test('Auto sign-out triggers at 10 minutes of inactivity and resets on interaction', () {
    final appState = AppState();
    expect(appState.sessionTimeoutMinutes, 10);

    appState.isLoggedIn = true;
    appState.currentUser = const AppUser(
      collectorId: 'COL-TEST',
      username: 'tester',
      fullName: 'Test User',
    );
    appState.lastActivityTime = DateTime.now().subtract(const Duration(minutes: 9, seconds: 50));

    // Under 10 minutes: remains signed in
    appState.checkInactivityTimeout();
    expect(appState.isLoggedIn, isTrue);
    expect(appState.wasLoggedOutDueToInactivity, isFalse);

    // Interaction resets the 10-minute timer
    appState.userInteracted();
    expect(DateTime.now().difference(appState.lastActivityTime).inSeconds, lessThan(2));

    // After 10 minutes of inactivity: automatically signs out
    appState.lastActivityTime = DateTime.now().subtract(const Duration(minutes: 10));
    appState.checkInactivityTimeout();
    expect(appState.isLoggedIn, isFalse);
    expect(appState.wasLoggedOutDueToInactivity, isTrue);
    expect(appState.currentUser.collectorId, isEmpty);

    // Notice clears cleanly
    appState.clearInactivityNotice();
    expect(appState.wasLoggedOutDueToInactivity, isFalse);

    // Manual logout does not show inactivity notice
    appState.isLoggedIn = true;
    appState.logout();
    expect(appState.isLoggedIn, isFalse);
    expect(appState.wasLoggedOutDueToInactivity, isFalse);

    appState.dispose();
  });

  testWidgets('Inactivity sign-out pops pushed routes back to LoginScreen with notice', (WidgetTester tester) async {
    final appState = AppState();
    appState.isLoggedIn = true;
    appState.currentUser = const AppUser(
      collectorId: 'COL-ADMIN',
      username: 'admin',
      fullName: 'Admin User',
      accessLevel: 'Admin',
    );
    appState.lastActivityTime = DateTime.now();

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: appState,
        child: const JayPharmaApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    // Push a sub-screen onto the navigator stack
    appState.navigatorKey.currentState!.push(
      MaterialPageRoute(
        builder: (_) => const Scaffold(body: Text('Sub Screen')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sub Screen'), findsOneWidget);

    // Simulate 10 minutes passing with no activity
    appState.lastActivityTime = DateTime.now().subtract(const Duration(minutes: 10, seconds: 1));
    appState.checkInactivityTimeout();
    await tester.pumpAndSettle();

    expect(find.text('Sub Screen'), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.textContaining('10 minutes of inactivity'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    appState.dispose();
  });
}
