import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../data/services/media_server_client_factory.dart';
import '../../../data/services/plugin_sync_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/seerr_preferences.dart';
import '../../../playback/capability_top_up.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/focus/dpad_keys.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../theme/app_theme_controller.dart';
import '../syncplay/syncplay_screen.dart';
import 'setup_wizard_gate.dart';
import 'setup_wizard_previews.dart';

/// The media bar choices, in the order the wizard offers them.
const _mediaBarModes = [
  UserPreferences.mediaBarModeMoonfin,
  UserPreferences.mediaBarModeMakd,
  UserPreferences.mediaBarModeBookshelf,
  UserPreferences.mediaBarModeGallery,
  UserPreferences.mediaBarModeBanner,
  UserPreferences.mediaBarModeOff,
];

/// One pickable answer to a wizard question.
class _SetupOption {
  const _SetupOption({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;
}

/// The first thing a new user sees after signing in.
///
/// Three questions about how the app should look, then a screen showing what
/// else is in here. It only ever asks about things it can't work out on its
/// own, and only about things a person can answer by looking.
class SetupWizardScreen extends StatefulWidget {
  const SetupWizardScreen({super.key});

  @override
  State<SetupWizardScreen> createState() => _SetupWizardScreenState();
}

class _SetupWizardScreenState extends State<SetupWizardScreen> {
  final _prefs = GetIt.instance<UserPreferences>();
  final _gate = GetIt.instance<SetupWizardGate>();

  final _scopeNode = FocusScopeNode(debugLabel: 'setupWizard');
  final _skipNode = FocusNode(debugLabel: 'setupWizardSkip');

  /// One node per option, kept for the life of the wizard and tied to the
  /// option's place in its step rather than to which one is chosen. A node that
  /// moved with the selection would be handed to a different widget the moment
  /// somebody pressed an option, and focus would be dropped on the press that
  /// caused it.
  final _optionNodes = <String, FocusNode>{};

  List<SetupStep> _steps = const [];
  int _index = 0;
  bool _ready = false;
  bool _leaving = false;
  bool _advancing = true;

  // Held rather than written as they are chosen. Each write kicks off a full
  // profile push that the plugin then echoes back, so four of them across four
  // screens becomes one batch at the end.
  String? _mediaBar;
  HomeRowsStyle? _homeRows;
  DetailScreenStyle? _detailStyle;

  /// The viewer's own artwork for the demos. Null until it arrives, and stays
  /// null on an empty or unreachable library, which the demos draw as shapes.
  SetupArtwork? _artwork;

  MediaServerClient? get _client {
    try {
      return GetIt.instance<MediaServerClientFactory>().getActiveClient();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _scopeNode.dispose();
    _skipNode.dispose();
    for (final node in _optionNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  FocusNode _optionNode(SetupStep step, int index) => _optionNodes.putIfAbsent(
    '${step.name}:$index',
    () => FocusNode(debugLabel: 'setup_${step.name}_$index'),
  );

  /// Puts focus on the option the current step opens with.
  ///
  /// A remote needs this said out loud on every step. The outgoing step still
  /// holds focus while the two of them cross fade, so the incoming one can't
  /// take it by asking for it on the way in, and once the old step leaves
  /// nothing is focused at all, which on a TV means every button is dead.
  ///
  /// Touch is left alone. Nothing there moves focus once it lands, so a ring
  /// put on an option at the start of a step would sit on it for good and read
  /// as a second kind of selection next to the real one.
  void _focusStepOpening({int attempt = 0}) {
    if (PlatformDetection.useMobileUi) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_ready) return;
      final step = _steps[_index];
      final node = _optionNode(step, _openingOptionFor(step));
      if (node.context != null) {
        node.requestFocus();
        return;
      }
      // A TV can take a moment to get the first frame out, and the step has to
      // be on screen before anything in it can be focused.
      if (attempt < 20) {
        Future<void>.delayed(
          const Duration(milliseconds: 50),
          () => _focusStepOpening(attempt: attempt + 1),
        );
      }
    });
  }

  /// The option a step should land on, which is whatever is chosen already.
  int _openingOptionFor(SetupStep step) => switch (step) {
    SetupStep.mediaBar =>
      _mediaBarModes
          .indexOf(
            _mediaBar ??
                UserPreferences.normalizeMediaBarMode(
                  _prefs.get(UserPreferences.mediaBarMode),
                ),
          )
          .clamp(0, _mediaBarModes.length - 1),
    SetupStep.homeRows =>
      (_homeRows ?? _prefs.get(UserPreferences.homeRowsStyle)) ==
              HomeRowsStyle.v2
          ? 1
          : 0,
    SetupStep.detailStyle =>
      (_detailStyle ?? _prefs.get(UserPreferences.detailScreenStyle)) ==
              DetailScreenStyle.modern
          ? 1
          : 0,
    SetupStep.tour =>
      VisualThemeId.values
          .indexOf(_prefs.get(UserPreferences.visualTheme))
          .clamp(0, VisualThemeId.values.length - 1),
  };

  Future<void> _prepare() async {
    // Started before anything is awaited, so it has the whole wizard to finish
    // in. Whether the viewer answers or skips, playback is asked for after
    // this screen, which is the point of doing it here.
    unawaited(topUpPlaybackCapabilities());
    unawaited(_loadArtwork());

    final client = _client;
    if (client == null) {
      _giveUpForNow();
      return;
    }

    final settled = await _gate.waitForSettings(client);
    if (!mounted) return;
    if (!settled) {
      _giveUpForNow();
      return;
    }

    final steps = _gate.remainingSteps();
    if (steps.isEmpty) {
      // Everything here was answered on another device. Nothing to show, and
      // nothing to ask again.
      await _gate.markComplete(client);
      _goHome();
      return;
    }

    setState(() {
      _steps = steps;
      _ready = true;
    });
    _focusStepOpening();
  }

  Future<void> _loadArtwork() async {
    final client = _client;
    if (client == null) return;
    final art = await loadSetupArtwork(client);
    if (art == null || !mounted) return;
    setState(() => _artwork = art);
  }

  /// Stand down without marking anything done, so a later launch can try again.
  void _giveUpForNow() {
    _gate.deferThisLaunch();
    _goHome();
  }

  void _goHome() => _leaveFor(Destinations.home);

  void _leaveFor(String destination) {
    if (_leaving || !mounted) return;
    _leaving = true;
    context.go(destination);
  }

  /// Ends the wizard, then opens a screen that has no route of its own.
  ///
  /// The navigator is taken before finishing, since finishing replaces this
  /// route and there is no context left to ask afterwards.
  Future<void> _finishThenPush(WidgetBuilder builder) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    await _finish();
    navigator.push(MaterialPageRoute<void>(builder: builder));
  }

  Future<void> _finish({String destination = Destinations.home}) async {
    final client = _client;

    await _prefs.batchNotifications(() async {
      final mediaBar = _mediaBar;
      if (mediaBar != null) {
        await _prefs.set(UserPreferences.mediaBarMode, mediaBar);
      }
      final homeRows = _homeRows;
      if (homeRows != null) {
        await _prefs.set(UserPreferences.homeRowsStyle, homeRows);
      }
      final detailStyle = _detailStyle;
      if (detailStyle != null) {
        await _prefs.set(UserPreferences.detailScreenStyle, detailStyle);
      }
    });

    if (client != null) await _gate.markComplete(client);
    _leaveFor(destination);
  }

  /// Leaves without answering anything, and without being asked again.
  ///
  /// Skipping is an answer in its own right: it means stop asking. What it
  /// mustn't do is write the defaults, which would mark them as deliberate choices
  /// and stop any future device from asking either.
  Future<void> _skip() async {
    final client = _client;
    if (client != null) await _gate.markComplete(client);
    _goHome();
  }

  void _advance() {
    if (_index >= _steps.length - 1) {
      unawaited(_finish());
      return;
    }
    setState(() {
      _advancing = true;
      _index++;
    });
    _focusStepOpening();
  }

  void _goBack() {
    if (_index == 0) return;
    setState(() {
      _advancing = false;
      _index--;
    });
    _focusStepOpening();
  }

  /// On a remote, BACK moves to Skip first, so leaving is always something the
  /// user chose to press twice and they can see where the press landed. Touch
  /// draws no focus, so the same first press would read as a back button that
  /// does nothing, and there it takes the way out straight away.
  void _handleBack() {
    if (PlatformDetection.useMobileUi || _skipNode.hasFocus) {
      unawaited(_skip());
      return;
    }
    _skipNode.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (!event.logicalKey.isBackKey) return KeyEventResult.ignored;
    _handleBack();
    return KeyEventResult.handled;
  }

  double get _maxWidth {
    if (PlatformDetection.useLeanbackUi) return 1680;
    if (PlatformDetection.useMobileUi) return 460;
    return 1480;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        backgroundColor: AppColorScheme.background,
        body: FocusScope(
          node: _scopeNode,
          autofocus: true,
          // The route owns the whole screen, so the scope is the trap: there's
          // nothing outside it for focus to travel to, and traversal already
          // stops rather than wrapping at the ends of a row.
          child: Focus(
            onKeyEvent: _onKey,
            canRequestFocus: false,
            skipTraversal: true,
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              // Phones put their own navigation over the bottom of the screen,
              // and the buttons this screen ends on are exactly where it lands.
              child: SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: _maxWidth),
                    child: _buildSurface(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSurface() {
    final isMobile = PlatformDetection.useMobileUi;
    final radius = AppRadius.circular(isMobile ? 22 : 28);

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isMobile ? AppSpacing.spaceSm : AppSpacing.spaceXl,
        vertical: isMobile ? AppSpacing.spaceSm : AppSpacing.spaceXl,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppColorScheme.background.withValues(alpha: 0.97),
                AppColorScheme.surface.withValues(alpha: 0.96),
              ],
            ),
            borderRadius: radius,
            border: Border.fromBorderSide(
              ThemeRegistry.active.borders.chipBorder.copyWith(
                color: AppColorScheme.onSurface.withValues(alpha: 0.22),
              ),
            ),
            boxShadow: [
              BoxShadow(
                color: AppColorScheme.scrim.withValues(alpha: 0.35),
                blurRadius: isMobile ? 24 : 40,
                spreadRadius: 1,
              ),
            ],
          ),
          padding: EdgeInsets.all(
            isMobile ? AppSpacing.spaceLg : AppSpacing.space2xl,
          ),
          child: _ready
              ? _buildStep(context)
              : const Center(child: CircularProgressIndicator()),
        ),
      ),
    );
  }

  Widget _buildStep(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final step = _steps[_index];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTopBar(l10n),
        SizedBox(
          height: PlatformDetection.useMobileUi
              ? AppSpacing.spaceMd
              : AppSpacing.spaceXl,
        ),
        Text(
          _questionFor(step, l10n),
          style: TextStyle(
            color: AppColorScheme.onSurface,
            fontSize: PlatformDetection.useMobileUi
                ? AppTypography.fontSizeLg
                : AppTypography.fontSize2xl,
            fontWeight: FontWeight.w600,
            height: 1.2,
          ),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            switchInCurve: Curves.easeOutCubic,
            transitionBuilder: (child, animation) {
              final offset = Tween<Offset>(
                begin: Offset(_advancing ? 0.06 : -0.06, 0),
                end: Offset.zero,
              ).animate(animation);
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(position: offset, child: child),
              );
            },
            child: KeyedSubtree(
              key: ValueKey(step),
              child: Center(child: _buildStepBody(step, l10n)),
            ),
          ),
        ),
        _buildActions(l10n),
      ],
    );
  }

  Widget _buildTopBar(AppLocalizations l10n) {
    return Row(
      children: [
        Row(
          spacing: AppSpacing.spaceSm,
          children: [
            for (var i = 0; i < _steps.length; i++)
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i == _index
                      ? AppColorScheme.onSurface
                      : AppColorScheme.onSurface.withValues(alpha: 0.24),
                ),
              ),
          ],
        ),
        const Spacer(),
        _SetupTextButton(
          label: l10n.setupSkip,
          focusNode: _skipNode,
          order: 90,
          onPressed: () => unawaited(_skip()),
        ),
      ],
    );
  }

  String _questionFor(SetupStep step, AppLocalizations l10n) => switch (step) {
    SetupStep.mediaBar => l10n.setupMediaBarQuestion,
    SetupStep.homeRows => l10n.setupHomeRowsQuestion,
    SetupStep.detailStyle => l10n.setupDetailQuestion,
    SetupStep.tour => l10n.setupTourQuestion,
  };

  Widget _buildStepBody(SetupStep step, AppLocalizations l10n) =>
      switch (step) {
        SetupStep.mediaBar => _buildMediaBarStep(l10n),
        SetupStep.homeRows => _buildHomeRowsStep(l10n),
        SetupStep.detailStyle => _buildDetailStyleStep(l10n),
        SetupStep.tour => _SetupTourStep(
          prefs: _prefs,
          themeNode: (index) => _optionNode(SetupStep.tour, index),
          onLeaveFor: (destination) =>
              unawaited(_finish(destination: destination)),
          onLeaveAndOpen: (builder) => unawaited(_finishThenPush(builder)),
        ),
      };

  /// One live demo of the current choice, with the choices themselves next to
  /// it, so picking an option shows what it does to the screen.
  ///
  /// The demo is a whole screen in miniature, so it wants width on a TV or a
  /// desktop and height on a phone. That's why the options sit beside it on
  /// one and under it on the other.
  Widget _buildShowcase({
    required SetupStep step,
    required Object demoKey,
    required Widget demo,
    required List<_SetupOption> options,
    String? caption,
  }) {
    final isMobile = PlatformDetection.useMobileUi;
    final preview = Center(
      child: SetupPreview(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          child: KeyedSubtree(key: ValueKey(demoKey), child: demo),
        ),
      ),
    );

    final captionText = caption == null
        ? null
        : Text(
            caption,
            textAlign: isMobile ? TextAlign.center : TextAlign.start,
            style: TextStyle(
              color: AppColorScheme.onSurface.withValues(alpha: 0.6),
              fontSize: AppTypography.fontSizeSm,
              height: 1.3,
            ),
          );

    if (isMobile) {
      return Column(
        children: [
          Expanded(child: preview),
          if (captionText != null) ...[
            const SizedBox(height: AppSpacing.spaceSm),
            captionText,
          ],
          const SizedBox(height: AppSpacing.spaceMd),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: AppSpacing.spaceSm,
            runSpacing: AppSpacing.spaceSm,
            children: [
              for (var i = 0; i < options.length; i++)
                _OptionChip(
                  order: i,
                  option: options[i],
                  focusNode: _optionNode(step, i),
                ),
            ],
          ),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: preview),
        const SizedBox(width: AppSpacing.spaceXl),
        SizedBox(
          width: 320,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < options.length; i++) ...[
                  if (i > 0) const SizedBox(height: AppSpacing.spaceSm),
                  _OptionChip(
                    order: i,
                    option: options[i],
                    focusNode: _optionNode(step, i),
                    fullWidth: true,
                  ),
                ],
                if (captionText != null) ...[
                  const SizedBox(height: AppSpacing.spaceMd),
                  captionText,
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMediaBarStep(AppLocalizations l10n) {
    final labels = {
      UserPreferences.mediaBarModeMoonfin: l10n.mediaBarModeMoonfin,
      UserPreferences.mediaBarModeMakd: l10n.mediaBarModeMakd,
      UserPreferences.mediaBarModeBookshelf: l10n.mediaBarModeBookshelf,
      UserPreferences.mediaBarModeGallery: l10n.mediaBarModeGallery,
      UserPreferences.mediaBarModeBanner: l10n.mediaBarModeBanner,
      UserPreferences.mediaBarModeOff: l10n.mediaBarModeOff,
    };
    // Normalized so a mode the server sent under an older name still matches
    // one of the options, and typed so the null aware fallback can't widen it.
    final String selected =
        _mediaBar ??
        UserPreferences.normalizeMediaBarMode(
          _prefs.get(UserPreferences.mediaBarMode),
        );

    return _buildShowcase(
      step: SetupStep.mediaBar,
      demoKey: selected,
      demo: mediaBarPreview(selected, _artwork),
      options: [
        for (final mode in _mediaBarModes)
          _SetupOption(
            label: labels[mode] ?? mode,
            selected: selected == mode,
            onPressed: () => setState(() => _mediaBar = mode),
          ),
      ],
    );
  }

  Widget _buildHomeRowsStep(AppLocalizations l10n) {
    final selected = _homeRows ?? _prefs.get(UserPreferences.homeRowsStyle);
    final modern = selected == HomeRowsStyle.v2;
    return _buildShowcase(
      step: SetupStep.homeRows,
      demoKey: modern,
      demo: homeRowsPreview(modern: modern, art: _artwork),
      caption: modern ? l10n.setupRowsModernHint : l10n.setupRowsClassicHint,
      options: [
        _SetupOption(
          label: l10n.setupStyleClassic,
          selected: !modern,
          onPressed: () => setState(() => _homeRows = HomeRowsStyle.v1),
        ),
        _SetupOption(
          label: l10n.setupStyleModern,
          selected: modern,
          onPressed: () => setState(() => _homeRows = HomeRowsStyle.v2),
        ),
      ],
    );
  }

  Widget _buildDetailStyleStep(AppLocalizations l10n) {
    final selected =
        _detailStyle ?? _prefs.get(UserPreferences.detailScreenStyle);
    final modern = selected == DetailScreenStyle.modern;
    return _buildShowcase(
      step: SetupStep.detailStyle,
      demoKey: modern,
      demo: detailStylePreview(modern: modern, art: _artwork),
      caption: modern
          ? l10n.setupDetailModernHint
          : l10n.setupDetailClassicHint,
      options: [
        _SetupOption(
          label: l10n.setupStyleClassic,
          selected: !modern,
          onPressed: () =>
              setState(() => _detailStyle = DetailScreenStyle.classic),
        ),
        _SetupOption(
          label: l10n.setupStyleModern,
          selected: modern,
          onPressed: () =>
              setState(() => _detailStyle = DetailScreenStyle.modern),
        ),
      ],
    );
  }

  Widget _buildActions(AppLocalizations l10n) {
    final isLast = _index >= _steps.length - 1;
    return Row(
      children: [
        if (_index > 0)
          _SetupTextButton(label: l10n.back, order: 91, onPressed: _goBack),
        const Spacer(),
        if (!isLast)
          _SetupTextButton(
            label: l10n.setupNotNow,
            order: 92,
            onPressed: _advance,
          ),
        const SizedBox(width: AppSpacing.spaceLg),
        _SetupPrimaryButton(
          label: isLast ? l10n.done : l10n.next,
          order: 93,
          onPressed: _advance,
        ),
      ],
    );
  }
}

/// Anything in the wizard a person can land on and press.
///
/// One place for it so the remote, the pointer and the keyboard all behave the
/// same wherever they are, and so focus looks like focus does everywhere else.
class _Focusable extends StatefulWidget {
  const _Focusable({
    required this.order,
    required this.onPressed,
    required this.builder,
    this.focusNode,
  });

  final int order;
  final VoidCallback onPressed;
  final Widget Function(bool focused) builder;
  final FocusNode? focusNode;

  @override
  State<_Focusable> createState() => _FocusableState();
}

class _FocusableState extends State<_Focusable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return FocusTraversalOrder(
      order: NumericFocusOrder(widget.order.toDouble()),
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: (value) => setState(() => _focused = value),
        onKeyEvent: (node, event) {
          if (!isActivateKey(event)) return KeyEventResult.ignored;
          widget.onPressed();
          return KeyEventResult.handled;
        },
        child: MouseRegion(
          // A pointer moving over something is the same intent a remote spells
          // out by travelling to it, so hovering takes focus and the highlight
          // follows the mouse. Touch sends no hover, so it stays clear.
          onEnter: (_) => widget.focusNode?.requestFocus(),
          child: GestureDetector(
            onTap: widget.onPressed,
            child: widget.builder(_focused),
          ),
        ),
      ),
    );
  }
}

/// One pickable choice beside the demo. Selecting it is what changes the demo,
/// so the chip itself only needs to carry the name.
///
/// [fullWidth] is the shape it takes where the options run down a column, which
/// gives a remote one straight line to travel and a pointer a wider target.
class _OptionChip extends StatelessWidget {
  const _OptionChip({
    required this.order,
    required this.option,
    required this.focusNode,
    this.fullWidth = false,
  });

  final int order;
  final _SetupOption option;
  final FocusNode focusNode;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final accent = AppColorScheme.onSurface;
    final selected = option.selected;

    return _Focusable(
      order: order,
      focusNode: focusNode,
      onPressed: option.onPressed,
      builder: (focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.spaceLg,
          vertical: fullWidth ? AppSpacing.spaceMd : AppSpacing.spaceSm,
        ),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: selected ? 0.1 : 0.03),
          borderRadius: AppRadius.circular(fullWidth ? 12 : 24),
          border: Border.all(
            color: focused
                ? accent
                : accent.withValues(alpha: selected ? 0.5 : 0.14),
            width: focused ? 2 : 1,
          ),
          boxShadow: focused
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.3),
                    blurRadius: 18,
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: fullWidth ? MainAxisSize.max : MainAxisSize.min,
          spacing: AppSpacing.spaceXs,
          children: [
            if (selected)
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent,
                ),
              ),
            Flexible(
              child: Text(
                option.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? accent : accent.withValues(alpha: 0.7),
                  fontSize: AppTypography.fontSizeSm,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SetupTextButton extends StatelessWidget {
  const _SetupTextButton({
    required this.label,
    required this.order,
    required this.onPressed,
    this.focusNode,
  });

  final String label;
  final int order;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return _Focusable(
      order: order,
      focusNode: focusNode,
      onPressed: onPressed,
      builder: (focused) => Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spaceSm,
          vertical: AppSpacing.spaceXs,
        ),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: focused ? AppColorScheme.onSurface : Colors.transparent,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: AppColorScheme.onSurface.withValues(
              alpha: focused ? 1 : 0.62,
            ),
            fontSize: AppTypography.fontSizeSm,
          ),
        ),
      ),
    );
  }
}

class _SetupPrimaryButton extends StatelessWidget {
  const _SetupPrimaryButton({
    required this.label,
    required this.order,
    required this.onPressed,
  });

  final String label;
  final int order;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return _Focusable(
      order: order,
      onPressed: onPressed,
      builder: (focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spaceXl,
          vertical: AppSpacing.spaceSm,
        ),
        decoration: BoxDecoration(
          color: AppColorScheme.accent,
          borderRadius: AppRadius.circular(8),
          boxShadow: focused
              ? [
                  BoxShadow(
                    color: AppColorScheme.accent.withValues(alpha: 0.5),
                    blurRadius: 18,
                    spreadRadius: 1,
                  ),
                ]
              : null,
          border: Border.all(
            color: focused ? AppColorScheme.onSurface : Colors.transparent,
            width: 2,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: AppColorScheme.onAccent,
            fontSize: AppTypography.fontSizeSm,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// The closing screen: pick a look, then a way into the things a new user would
/// otherwise never find. Only the theme writes anything.
class _SetupTourStep extends StatefulWidget {
  const _SetupTourStep({
    required this.prefs,
    required this.themeNode,
    required this.onLeaveFor,
    required this.onLeaveAndOpen,
  });

  final UserPreferences prefs;

  /// Ends the wizard and lands on the given route.
  ///
  /// Walking off to one of these without finishing first would trip the
  /// router's own rule that setup comes before everything, and it would send
  /// the viewer straight back to the first question.
  final void Function(String destination) onLeaveFor;

  /// The same, for a screen reached by pushing rather than by route.
  final void Function(WidgetBuilder builder) onLeaveAndOpen;

  /// Nodes owned by the wizard, so the step can be landed on from a remote
  /// without the swatches having to guess when focus is theirs to take.
  final FocusNode Function(int index) themeNode;

  @override
  State<_SetupTourStep> createState() => _SetupTourStepState();
}

class _SetupTourStepState extends State<_SetupTourStep> {
  bool get _seerrAvailable {
    try {
      return GetIt.instance<PluginSyncService>().seerrAvailable;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final active = widget.prefs.get(UserPreferences.visualTheme);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.spaceLg,
        children: [
          Text(
            l10n.setupPickALook,
            style: TextStyle(
              color: AppColorScheme.onSurface.withValues(alpha: 0.62),
              fontSize: AppTypography.fontSizeSm,
            ),
          ),
          Wrap(
            spacing: AppSpacing.spaceMd,
            runSpacing: AppSpacing.spaceMd,
            children: [
              for (var i = 0; i < VisualThemeId.values.length; i++)
                _ThemeSwatch(
                  order: i,
                  theme: VisualThemeId.values[i],
                  selected: active == VisualThemeId.values[i],
                  focusNode: widget.themeNode(i),
                  // Written straight away rather than held back with the
                  // rest, because the point is that the wizard restyles
                  // around you as you move across the row.
                  onPressed: () async {
                    await widget.prefs.set(
                      UserPreferences.visualTheme,
                      VisualThemeId.values[i],
                    );
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
          Wrap(
            spacing: AppSpacing.spaceMd,
            runSpacing: AppSpacing.spaceMd,
            children: [
              if (_seerrAvailable)
                _TourTile(
                  order: 20,
                  icon: Icons.add_circle_outline_rounded,
                  // Named the way the rest of the app names it, since a user
                  // may have rebranded it to Jellyseerr or Overseerr.
                  label: GetIt.instance<SeerrPreferences>().labelOrDefault(
                    l10n.seerr,
                  ),
                  hint: l10n.setupTourRequestsHint,
                  onPressed: () =>
                      widget.onLeaveFor(Destinations.seerrDiscover),
                ),
              _TourTile(
                order: 21,
                icon: Icons.groups_rounded,
                label: l10n.syncPlay,
                hint: l10n.setupTourSyncPlayHint,
                onPressed: () =>
                    widget.onLeaveAndOpen((_) => const SyncPlayScreen()),
              ),
              _TourTile(
                order: 22,
                icon: Icons.live_tv_rounded,
                label: l10n.liveTv,
                hint: l10n.setupTourLiveTvHint,
                onPressed: () => widget.onLeaveFor(Destinations.liveTvGuide),
              ),
              _TourTile(
                order: 23,
                icon: Icons.settings_rounded,
                label: l10n.settings,
                hint: l10n.setupTourSettingsHint,
                onPressed: () => widget.onLeaveFor(Destinations.settings),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({
    required this.order,
    required this.theme,
    required this.selected,
    required this.focusNode,
    required this.onPressed,
  });

  final int order;
  final VisualThemeId theme;
  final bool selected;
  final FocusNode focusNode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final label = switch (theme) {
      VisualThemeId.moonfin => l10n.themeMoonfin,
      VisualThemeId.neonPulse => l10n.themeNeonPulse,
      VisualThemeId.glass => l10n.themeGlass,
      VisualThemeId.eightbitHero => l10n.theme8BitHero,
    };
    final spec = ThemeRegistry.resolveById(
      AppThemeController.builtInThemeIdFor(theme),
    );

    return _Focusable(
      order: order,
      focusNode: focusNode,
      onPressed: onPressed,
      builder: (focused) => Column(
        spacing: AppSpacing.spaceXs,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: AppColorScheme.surface,
              borderRadius: AppRadius.circular(10),
              border: Border.all(
                color: focused
                    ? AppColorScheme.onSurface
                    : AppColorScheme.onSurface.withValues(
                        alpha: selected ? 0.4 : 0.16,
                      ),
                width: focused ? 2 : 1,
              ),
              boxShadow: focused
                  ? [
                      BoxShadow(
                        color: AppColorScheme.onSurface.withValues(alpha: 0.3),
                        blurRadius: 18,
                      ),
                    ]
                  : null,
            ),
            // The theme in its own colours, so the row of swatches is a row of
            // answers rather than a row of empty boxes.
            child: themeSwatch(spec),
          ),
          Text(
            label,
            style: TextStyle(
              color: AppColorScheme.onSurface.withValues(
                alpha: selected ? 1 : 0.62,
              ),
              fontSize: AppTypography.fontSizeXs,
            ),
          ),
        ],
      ),
    );
  }
}

class _TourTile extends StatelessWidget {
  const _TourTile({
    required this.order,
    required this.icon,
    required this.label,
    required this.hint,
    required this.onPressed,
  });

  final int order;
  final IconData icon;
  final String label;
  final String hint;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return _Focusable(
      order: order,
      onPressed: onPressed,
      builder: (focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 200,
        padding: const EdgeInsets.all(AppSpacing.spaceMd),
        decoration: BoxDecoration(
          color: AppColorScheme.surface,
          borderRadius: AppRadius.circular(10),
          border: Border.all(
            color: focused
                ? AppColorScheme.onSurface
                : AppColorScheme.onSurface.withValues(alpha: 0.16),
            width: focused ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.spaceXs,
          children: [
            Row(
              spacing: AppSpacing.spaceSm,
              children: [
                Icon(icon, size: 18, color: AppColorScheme.onSurface),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColorScheme.onSurface,
                      fontSize: AppTypography.fontSizeSm,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            Text(
              hint,
              style: TextStyle(
                color: AppColorScheme.onSurface.withValues(alpha: 0.6),
                fontSize: AppTypography.fontSizeXs,
                height: 1.3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
