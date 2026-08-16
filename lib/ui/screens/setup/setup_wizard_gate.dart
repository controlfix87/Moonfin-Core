import 'package:get_it/get_it.dart';
import 'package:server_core/server_core.dart';

import '../../../data/services/connectivity_service.dart';
import '../../../data/services/media_server_client_factory.dart';
import '../../../data/services/plugin_sync_service.dart';
import '../../../preference/user_preferences.dart';

/// Which questions the first-run wizard still has to ask, in the order shown.
///
/// [tour] is never suppressed, since it asks nothing that could already have
/// been answered.
enum SetupStep { mediaBar, homeRows, detailStyle, tour }

/// Decides whether the wizard runs, and for which steps.
///
/// The router asks this on every navigation, so [shouldRun] stays a couple of
/// preference reads and never touches the network. Anything slow happens
/// inside the wizard itself.
class SetupWizardGate {
  SetupWizardGate(this._prefs);

  final UserPreferences _prefs;

  /// Set when a run is abandoned before it can finish, because the server was
  /// out of reach or its settings never arrived. Without it the router would
  /// send the user straight back in on the next navigation and strand them.
  /// In memory only, so the next launch tries again.
  bool _deferredThisLaunch = false;

  /// Set while an explicit re-run from settings is in flight, so the router
  /// leaves it alone even though the server is already marked as set up.
  bool _rerunning = false;

  /// Keyed by server id rather than address, so moving a server to a new URL
  /// doesn't read as one nobody has set up yet. It's the same pairing the
  /// settings themselves are scoped by, so the flag can't drift from the
  /// answers it stands for.
  String? _serverKeyFor(MediaServerClient client) {
    final userId = client.userId;
    if (userId == null || userId.isEmpty) return null;

    var serverId = client.baseUrl;
    if (GetIt.instance.isRegistered<MediaServerClientFactory>()) {
      for (final entry
          in GetIt.instance<MediaServerClientFactory>().clients.entries) {
        if (identical(entry.value, client)) {
          serverId = entry.key;
          break;
        }
      }
    }
    return '${serverId}_$userId';
  }

  bool _isCompleteFor(String serverKey) =>
      _prefs.get(UserPreferences.setupWizardVersionForServer(serverKey)) >=
      UserPreferences.setupWizardVersion;

  bool shouldRun(MediaServerClient client) {
    if (_rerunning) return true;
    if (_deferredThisLaunch) return false;
    // An install that was already signed in when the wizard shipped is left
    // alone, however few of the questions it happens to have answers for.
    if (_prefs.get(UserPreferences.setupWizardSuppressed)) return false;

    // A server we can't reach can neither serve the previews nor resolve the
    // settings the wizard would otherwise overwrite. Leave the flag unwritten
    // so a later launch, on a better network, still gets the chance.
    if (GetIt.instance.isRegistered<ConnectivityService>() &&
        !GetIt.instance<ConnectivityService>().canReachServer) {
      return false;
    }

    final serverKey = _serverKeyFor(client);
    if (serverKey == null) return false;
    if (_isCompleteFor(serverKey)) return false;
    return remainingSteps().isNotEmpty;
  }

  /// The steps still worth asking, in order.
  ///
  /// Anything already chosen drops out, which on a second device usually
  /// empties the list entirely and finishes the wizard without drawing a
  /// frame. A deliberate re-run asks everything, because going looking for it
  /// says more than the stored values do.
  List<SetupStep> remainingSteps() {
    if (_rerunning) return SetupStep.values;

    final steps = <SetupStep>[
      if (!_prefs.containsPreference(UserPreferences.mediaBarMode))
        SetupStep.mediaBar,
      if (!_prefs.containsPreference(UserPreferences.homeRowsStyle))
        SetupStep.homeRows,
      if (!_prefs.containsPreference(UserPreferences.detailScreenStyle))
        SetupStep.detailStyle,
    ];
    // The tour only pays for itself alongside something else. On its own it is
    // a splash screen between the user and the app they came to open.
    if (steps.isEmpty) return const [];
    return [...steps, SetupStep.tour];
  }

  /// Waits for the server to hand over this user's settings.
  ///
  /// The plugin resolves a profile shortly after sign-in and applies it whole.
  /// Answering before that lands means watching the answers get overwritten a
  /// second later.
  Future<bool> waitForSettings(
    MediaServerClient client, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    // A re-run is asked for long after sign-in, so whatever the server had to
    // say arrived a while ago. Waiting again only risks refusing somebody who
    // went looking for this on purpose.
    if (_rerunning) return true;
    if (!GetIt.instance.isRegistered<PluginSyncService>()) return true;
    final sync = GetIt.instance<PluginSyncService>();

    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (sync.isSyncInitializedForServer(client)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    return sync.isSyncInitializedForServer(client);
  }

  /// Stand down for the rest of this launch without marking anything done.
  ///
  /// Ends a re-run as well. [shouldRun] answers the re-run before it looks at
  /// anything else, so leaving that set would have the router send them back
  /// to a wizard that has already given up, over and over.
  void deferThisLaunch() {
    _rerunning = false;
    _deferredThisLaunch = true;
  }

  /// Marks this server and user as set up, whether they answered every question
  /// or skipped the lot. Skipping is an answer: it means stop asking.
  Future<void> markComplete(MediaServerClient client) async {
    _rerunning = false;
    final serverKey = _serverKeyFor(client);
    if (serverKey == null) return;
    await _prefs.set(
      UserPreferences.setupWizardVersionForServer(serverKey),
      UserPreferences.setupWizardVersion,
    );
  }

  /// Asks every question again, whatever the stored values say.
  ///
  /// Cleared by [markComplete] and [deferThisLaunch], which between them cover
  /// every way out of the wizard.
  void beginRerun() {
    _rerunning = true;
    _deferredThisLaunch = false;
  }
}
