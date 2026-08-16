import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/data/services/media_server_client_factory.dart';
import 'package:moonfin/l10n/app_localizations.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/setup/setup_wizard_gate.dart';
import 'package:moonfin/ui/screens/setup/setup_wizard_screen.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A server that answers nothing, which is what the wizard sees while a first
/// scan is still running. The demos fall back to shapes and everything else on
/// the screen behaves the same.
class _FakeClient implements MediaServerClient {
  @override
  String get baseUrl => 'http://server';
  @override
  String? get userId => 'user';
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeFactory implements MediaServerClientFactory {
  @override
  MediaServerClient getActiveClient() => _FakeClient();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The wizard is the first thing a new user on a TV sees, and it's driven
/// entirely by a remote. These cover the chain that has to hold for that: focus
/// is somewhere to begin with, arrows move it, pressing an option keeps it, and
/// moving between steps hands it on rather than dropping it.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'pref_last_server_id': 'http://server',
      'pref_last_user_id': 'user',
    });
    final store = PreferenceStore();
    await store.init();
    final prefs = UserPreferences(store);
    await GetIt.instance.reset();
    GetIt.instance
      ..registerSingleton<UserPreferences>(prefs)
      ..registerSingleton<SetupWizardGate>(SetupWizardGate(prefs))
      ..registerSingleton<MediaServerClientFactory>(_FakeFactory());
  });

  tearDown(() => GetIt.instance.reset());

  Future<void> pumpWizard(
    WidgetTester tester,
    TargetPlatform platform, {
    Size? screen,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    tester.view.physicalSize =
        screen ??
        (platform == TargetPlatform.macOS
            ? const Size(1920, 1080)
            : const Size(412, 892));
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SetupWizardScreen(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
  }

  String? label() => FocusManager.instance.primaryFocus?.debugLabel;

  testWidgets('a desktop opens the first step with focus', (tester) async {
    await pumpWizard(tester, TargetPlatform.macOS);
    expect(label(), 'setup_mediaBar_0');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a TV opens the first step with focus', (tester) async {
    PlatformDetection.setTvMode(true);
    try {
      await pumpWizard(
        tester,
        TargetPlatform.android,
        screen: const Size(1920, 1080),
      );
      expect(label(), 'setup_mediaBar_0');
    } finally {
      PlatformDetection.setTvMode(false);
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // Touch never moves focus off whatever it lands on, so an option focused at
  // the start of a step would keep a ring for good and read as a second kind
  // of selection next to the one the viewer actually made.
  testWidgets('a phone opens the first step with nothing focused', (
    tester,
  ) async {
    await pumpWizard(tester, TargetPlatform.android);
    expect(label(), isNot('setup_mediaBar_0'));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('arrows move down and back up the options', (tester) async {
    await pumpWizard(tester, TargetPlatform.macOS);

    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(label(), 'setup_mediaBar_3');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(label(), 'setup_mediaBar_2');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('choosing an option leaves focus where it was', (tester) async {
    await pumpWizard(tester, TargetPlatform.macOS);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));

    expect(label(), 'setup_mediaBar_1');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('moving on hands focus to the next step', (tester) async {
    await pumpWizard(tester, TargetPlatform.macOS);

    await tester.tap(find.text('Next'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(label(), startsWith('setup_homeRows_'));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('back moves to Skip before it leaves', (tester) async {
    await pumpWizard(tester, TargetPlatform.macOS);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(label(), 'setupWizardSkip');
    debugDefaultTargetPlatformOverride = null;
  });
}
