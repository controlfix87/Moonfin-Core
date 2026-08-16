import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/setup/setup_wizard_gate.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeClient implements MediaServerClient {
  @override
  String get baseUrl => 'http://server';

  @override
  String? get userId => 'user';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A client with no signed-in user, which is what the router can briefly see
/// while a session is being torn down.
class _AnonymousClient extends _FakeClient {
  @override
  String? get userId => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late UserPreferences prefs;
  late SetupWizardGate gate;
  final client = _FakeClient();

  const serverKey = 'http://server_user';

  setUp(() async {
    // The wizard only ever runs with somebody signed in, and the settings it
    // asks about are stored per server and user. Without a scope to write into
    // they would land on unscoped keys and none of this would be realistic.
    SharedPreferences.setMockInitialValues({
      'pref_last_server_id': 'http://server',
      'pref_last_user_id': 'user',
    });
    final store = PreferenceStore();
    await store.init();
    prefs = UserPreferences(store);
    gate = SetupWizardGate(prefs);
  });

  group('what the wizard still has to ask', () {
    test('a fresh sign-in is asked everything, and ends on the tour', () {
      expect(gate.remainingSteps(), [
        SetupStep.mediaBar,
        SetupStep.homeRows,
        SetupStep.detailStyle,
        SetupStep.tour,
      ]);
      expect(gate.shouldRun(client), isTrue);
    });

    test('a question answered elsewhere is not asked again', () async {
      await prefs.set(
        UserPreferences.mediaBarMode,
        UserPreferences.mediaBarModeBanner,
      );

      expect(gate.remainingSteps(), [
        SetupStep.homeRows,
        SetupStep.detailStyle,
        SetupStep.tour,
      ]);
    });

    // The whole point of the second-device case: the account already knows how
    // it likes to look, so there's nothing worth interrupting anyone for.
    test(
      'an account that has answered everything is not shown the wizard',
      () async {
        await prefs.set(
          UserPreferences.mediaBarMode,
          UserPreferences.mediaBarModeGallery,
        );
        await prefs.set(UserPreferences.homeRowsStyle, HomeRowsStyle.v1);
        await prefs.set(
          UserPreferences.detailScreenStyle,
          DetailScreenStyle.classic,
        );

        expect(gate.remainingSteps(), isEmpty);
        expect(gate.shouldRun(client), isFalse);
      },
    );

    test('the tour never shows up on its own', () async {
      await prefs.set(
        UserPreferences.mediaBarMode,
        UserPreferences.mediaBarModeOff,
      );
      await prefs.set(UserPreferences.homeRowsStyle, HomeRowsStyle.v2);
      await prefs.set(
        UserPreferences.detailScreenStyle,
        DetailScreenStyle.modern,
      );

      expect(gate.remainingSteps(), isNot(contains(SetupStep.tour)));
    });
  });

  group('once it has had its turn', () {
    test('finishing stops it coming back', () async {
      await gate.markComplete(client);

      expect(gate.shouldRun(client), isFalse);
      expect(
        prefs.get(UserPreferences.setupWizardVersionForServer(serverKey)),
        UserPreferences.setupWizardVersion,
      );
    });

    // Writing the defaults here would look like deliberate choices to every
    // later device, and none of them would ever ask.
    test('skipping writes the flag and nothing else', () async {
      await gate.markComplete(client);

      expect(gate.shouldRun(client), isFalse);
      expect(prefs.containsPreference(UserPreferences.mediaBarMode), isFalse);
      expect(prefs.containsPreference(UserPreferences.homeRowsStyle), isFalse);
      expect(
        prefs.containsPreference(UserPreferences.detailScreenStyle),
        isFalse,
      );
    });

    test('a deliberate re-run asks everything again', () async {
      await prefs.set(
        UserPreferences.mediaBarMode,
        UserPreferences.mediaBarModeMakd,
      );
      await gate.markComplete(client);

      gate.beginRerun();

      expect(gate.shouldRun(client), isTrue);
      expect(gate.remainingSteps(), SetupStep.values);
    });

    test('finishing a re-run puts it away again', () async {
      gate.beginRerun();
      await gate.markComplete(client);

      expect(gate.shouldRun(client), isFalse);
    });
  });

  group('giving up without answering', () {
    // A run that can't finish mustn't strand anyone. The router asks on
    // every navigation, so without this it would bounce them straight back in.
    test('a deferred run stands down for the rest of the launch', () {
      expect(gate.shouldRun(client), isTrue);

      gate.deferThisLaunch();

      expect(gate.shouldRun(client), isFalse);
      expect(
        prefs.get(UserPreferences.setupWizardVersionForServer(serverKey)),
        0,
        reason: 'deferring is not finishing, so a later launch still asks',
      );
    });

    test('a client with nobody signed in is left alone', () {
      expect(gate.shouldRun(_AnonymousClient()), isFalse);
    });

    // Giving up mid re-run used to leave the re-run flag set, and since
    // shouldRun answers that first, the router sent them straight back to a
    // wizard that had already given up. The spinner never went away.
    test('a re-run that gives up does not get sent back in', () {
      gate.beginRerun();

      gate.deferThisLaunch();

      expect(gate.shouldRun(client), isFalse);
    });

    test('a re-run does not wait on settings that landed long ago', () async {
      gate.beginRerun();

      expect(
        await gate.waitForSettings(client, timeout: const Duration(days: 1)),
        isTrue,
        reason: 'asking on purpose is not a moment to refuse',
      );
    });
  });

  group('an install that predates the wizard', () {
    /// Builds preferences over [initial] the way a launch would, so the
    /// migration sees the store exactly as it found it.
    Future<UserPreferences> prefsWith(Map<String, Object> initial) async {
      SharedPreferences.setMockInitialValues(initial);
      final store = PreferenceStore();
      await store.init();
      return UserPreferences(store);
    }

    test('is never asked, however little it has answered', () async {
      final existing = await prefsWith({
        'pref_last_server_id': 'http://server',
        'pref_last_user_id': 'user',
      });
      await existing.markSetupWizardMigrated();

      final existingGate = SetupWizardGate(existing);

      expect(
        existingGate.remainingSteps(),
        isNotEmpty,
        reason: 'the questions are unanswered, so only the flag holds it back',
      );
      expect(existingGate.shouldRun(client), isFalse);
    });

    test('still gets the wizard when they go looking for it', () async {
      final existing = await prefsWith({
        'pref_last_server_id': 'http://server',
        'pref_last_user_id': 'user',
      });
      await existing.markSetupWizardMigrated();

      final existingGate = SetupWizardGate(existing)..beginRerun();

      expect(existingGate.shouldRun(client), isTrue);
    });

    test('a fresh install is left to be asked after it signs in', () async {
      final fresh = await prefsWith(const {});
      await fresh.markSetupWizardMigrated();

      expect(fresh.get(UserPreferences.setupWizardSuppressed), isFalse);
      expect(SetupWizardGate(fresh).shouldRun(client), isTrue);
    });

    test('the decision is only taken once', () async {
      final fresh = await prefsWith(const {});
      await fresh.markSetupWizardMigrated();

      // Signing in later must not read as an install that predates anything.
      await fresh.set(UserPreferences.lastServerId, 'http://server');
      await fresh.set(UserPreferences.lastUserId, 'user');
      await fresh.markSetupWizardMigrated();

      expect(fresh.get(UserPreferences.setupWizardSuppressed), isFalse);
    });
  });
}
