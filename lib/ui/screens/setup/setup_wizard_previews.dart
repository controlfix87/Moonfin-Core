import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../data/models/media_bar_slide_item.dart';
import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../../util/platform_detection.dart';
import '../../widgets/bounded_network_image.dart';
import '../../widgets/media_card.dart';
import '../../widgets/mediabar/bookshelf_layout.dart';
import '../../widgets/mediabar/gallery_coverflow.dart';
import '../../widgets/mediabar/gallery_layout.dart';

/// Demo screens for the layouts the wizard offers, drawn from the viewer's own
/// library so every choice shows the difference it would actually make.
///
/// Each demo is a whole screen laid out at the size a real one has on this
/// device, then scaled down to fit the slot it is shown in. That's what makes
/// the pictures honest: the cards, the shelf and the gallery are the same
/// widgets Home builds, given the same numbers, so a choice looks here the way
/// it will look once it's made. What the demos leave out is the plumbing the
/// real screens carry, view models, trailers and focus, none of which belongs
/// inside a picker.
///
/// A first run often lands mid scan, so when the library has nothing to show
/// yet the demos fall back to their own shapes rather than rendering empty.
class SetupPreview extends StatelessWidget {
  const SetupPreview({super.key, required this.child});

  final Widget child;

  /// The screen each demo is drawn for. Phones get a portrait one, everything
  /// else the widescreen a TV or a desktop window actually has.
  static Size get canvasSize => PlatformDetection.useMobileUi
      ? const Size(392, 782)
      : const Size(1280, 720);

  @override
  Widget build(BuildContext context) {
    final canvas = canvasSize;

    return AspectRatio(
      aspectRatio: canvas.width / canvas.height,
      child: ClipRRect(
        borderRadius: AppRadius.circular(10),
        child: ColoredBox(
          color: AppColorScheme.background,
          child: FittedBox(
            child: SizedBox.fromSize(
              size: canvas,
              child: MediaQuery(
                // The demo asks the same questions of MediaQuery that the real
                // screen does, so it has to be told about the screen it is
                // pretending to be rather than the slot it ends up in.
                data: MediaQuery.of(context).copyWith(
                  size: canvas,
                  padding: EdgeInsets.zero,
                  viewPadding: EdgeInsets.zero,
                  viewInsets: EdgeInsets.zero,
                  textScaler: TextScaler.noScaling,
                ),
                // These are the real cards and layouts, so without this the
                // remote could land inside a picture of a screen.
                child: ExcludeSemantics(
                  child: ExcludeFocus(child: IgnorePointer(child: child)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The viewer's own titles, in the shape the media bar layouts already take.
class SetupArtwork {
  const SetupArtwork({required this.slides});

  final List<MediaBarSlideItem> slides;

  /// The title the single item demos are built around. Has a backdrop when the
  /// library has any to give.
  MediaBarSlideItem get hero => slides.firstWhere(
    (item) => item.backdropUrl != null,
    orElse: () => slides.first,
  );
}

/// Pulls a handful of the viewer's own titles for the demos. Null when the
/// server has nothing usable yet, which the demos treat as their cue to fall
/// back to shapes.
Future<SetupArtwork?> loadSetupArtwork(MediaServerClient client) async {
  try {
    final response = await client.itemsApi.getItems(
      includeItemTypes: const ['Movie', 'Series'],
      recursive: true,
      sortBy: 'Random',
      limit: 14,
      fields:
          'Type,Genres,OfficialRating,CommunityRating,RunTimeTicks,'
          'ProductionYear,ImageTags,BackdropImageTags,Overview',
      enableImageTypes: 'Primary,Backdrop,Logo',
      imageTypeLimit: 1,
    );
    final slides = <MediaBarSlideItem>[];
    for (final data in (response['Items'] as List? ?? const [])) {
      if (data is! Map) continue;
      final id = data['Id']?.toString();
      if (id == null || id.isEmpty) continue;
      final tags = data['ImageTags'] as Map?;
      final primaryTag = tags?['Primary'] as String?;
      // Everything the demos draw leads with a poster, so a title without one
      // is no use to them.
      if (primaryTag == null) continue;
      final backdrops = data['BackdropImageTags'] as List?;
      final logoTag = tags?['Logo'] as String?;
      final runTimeTicks = data['RunTimeTicks'] as int?;
      slides.add(
        MediaBarSlideItem(
          itemId: id,
          serverId: data['ServerId']?.toString() ?? '',
          title: data['Name'] as String? ?? '',
          overview: data['Overview'] as String?,
          posterUrl: client.imageApi.getPrimaryImageUrl(
            id,
            tag: primaryTag,
            maxWidth: 400,
          ),
          backdropUrl: (backdrops != null && backdrops.isNotEmpty)
              ? client.imageApi.getBackdropImageUrl(
                  id,
                  tag: backdrops.first as String,
                  maxWidth: 1280,
                )
              : null,
          logoUrl: logoTag != null
              ? client.imageApi.getLogoImageUrl(id, tag: logoTag, maxWidth: 600)
              : null,
          officialRating: data['OfficialRating'] as String?,
          year: (data['ProductionYear'] as num?)?.toInt(),
          genres:
              (data['Genres'] as List?)?.cast<String>().take(3).toList() ??
              const [],
          runtime: runTimeTicks != null
              ? Duration(microseconds: runTimeTicks ~/ 10)
              : null,
          communityRating: (data['CommunityRating'] as num?)?.toDouble(),
          itemType: data['Type'] as String? ?? 'Movie',
        ),
      );
    }
    if (slides.isEmpty) return null;
    return SetupArtwork(slides: slides);
  } catch (_) {
    return null;
  }
}

MediaBarSlideItem? _nth(SetupArtwork? art, int i) {
  final slides = art?.slides;
  if (slides == null || slides.isEmpty) return null;
  return slides[i % slides.length];
}

Color get _placeholderFill => AppColorScheme.onSurface.withValues(alpha: 0.14);
Color get _strong => AppColorScheme.onSurface.withValues(alpha: 0.7);
Color get _weak => AppColorScheme.onSurface.withValues(alpha: 0.26);

/// Stands in for a line of text the demo has no real words for, like a row
/// heading, which carries the same weight on screen whatever it says.
Widget _textBar(double width, double height, Color color) => Container(
  width: width,
  height: height,
  decoration: BoxDecoration(
    color: color,
    borderRadius: AppRadius.circular(height / 2),
  ),
);

/// Artwork over a filled box, so a picture that is still on its way or never
/// arrives leaves the demo readable rather than leaving a hole in it.
Widget _image(String url, {int maxWidth = 1024}) => Stack(
  fit: StackFit.expand,
  children: [
    ColoredBox(color: _placeholderFill),
    BoundedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      maxWidth: maxWidth,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    ),
  ],
);

Widget _poster(MediaBarSlideItem? item, {double radius = 6}) => AspectRatio(
  aspectRatio: 2 / 3,
  child: ClipRRect(
    borderRadius: AppRadius.circular(radius),
    child: item?.posterUrl != null
        ? _image(item!.posterUrl!, maxWidth: 400)
        : ColoredBox(color: _placeholderFill),
  ),
);

/// The plane every backdrop demo sits on: the hero's own backdrop, or a plain
/// gradient when the library has none to give.
Widget _backdrop(SetupArtwork? art) {
  final url = art?.hero.backdropUrl;
  if (url == null) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColorScheme.accent.withValues(alpha: 0.3),
            AppColorScheme.surface,
          ],
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
  return _image(url, maxWidth: 1280);
}

/// The hero's name the way the real screens show it, the logo when there is
/// one and the title in text when there isn't. White on purpose, since it
/// always sits on a scrimmed image.
Widget _heroTitle(SetupArtwork? art, {required double height, double? width}) {
  final hero = art?.hero;
  final logo = hero?.logoUrl;
  if (logo != null) {
    return SizedBox(
      width: width,
      height: height,
      child: BoundedNetworkImage(
        imageUrl: logo,
        fit: BoxFit.contain,
        alignment: Alignment.bottomLeft,
        maxWidth: 600,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    );
  }
  if (hero != null) {
    return SizedBox(
      width: width,
      child: Text(
        hero.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: Colors.white,
          fontSize: height * 0.42,
          fontWeight: FontWeight.w700,
          height: 1.1,
        ),
      ),
    );
  }
  return _textBar(width ?? 220, height * 0.3, _strong);
}

/// Year, rating and genres, the line every screen puts under the title.
Widget _metadataLine(SetupArtwork? art, {double fontSize = 13}) {
  final hero = art?.hero;
  if (hero == null) return _textBar(160, 6, _weak);
  final parts = <String>[
    if (hero.year != null) '${hero.year}',
    if (hero.officialRating != null) hero.officialRating!,
    if (hero.itemType != 'Series' && hero.runtime != null)
      _runtime(hero.runtime!),
    if (hero.genres.isNotEmpty) hero.genres.join(' • '),
  ];
  if (parts.isEmpty) return const SizedBox.shrink();
  return Text(
    parts.join('  •  '),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: Colors.white.withValues(alpha: 0.86),
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
    ),
  );
}

String _runtime(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  return h > 0 ? '${h}h ${m}m' : '${m}m';
}

Widget _overview(
  SetupArtwork? art, {
  required int maxLines,
  double fontSize = 13,
  double? width,
}) {
  final text = art?.hero.overview;
  if (text == null || text.isEmpty) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < maxLines; i++) ...[
          if (i > 0) const SizedBox(height: 5),
          _textBar((width ?? 420) * (i == maxLines - 1 ? 0.6 : 1.0), 5, _weak),
        ],
      ],
    );
  }
  return SizedBox(
    width: width,
    child: Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white.withValues(alpha: 0.82),
        fontSize: fontSize,
        height: 1.4,
      ),
    ),
  );
}

Widget _playButton({
  double width = 132,
  double height = 38,
  double radius = 8,
}) => Container(
  width: width,
  height: height,
  decoration: BoxDecoration(
    color: AppColorScheme.accent,
    borderRadius: AppRadius.circular(radius),
  ),
  child: Icon(
    Icons.play_arrow_rounded,
    size: height * 0.62,
    color: AppColorScheme.onAccent,
  ),
);

Widget _secondaryButton({
  double width = 44,
  double height = 38,
  double radius = 8,
}) => Container(
  width: width,
  height: height,
  decoration: BoxDecoration(
    color: Colors.white.withValues(alpha: 0.16),
    borderRadius: AppRadius.circular(radius),
    border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
  ),
);

/// The ratings row the modern screen puts under the metadata, as the small
/// filled pills it draws rather than the numbers themselves.
Widget _ratingChips() => Wrap(
  spacing: 8,
  runSpacing: 8,
  children: [
    for (final width in const [104.0, 96.0, 86.0, 92.0, 88.0, 96.0, 84.0])
      Container(
        width: width,
        height: 30,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: AppRadius.circular(6),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
      ),
  ],
);

/// The full width Play the modern screen leads with, which is white rather
/// than accent coloured and rounded to a pill.
Widget _widePlayButton({double height = 54}) => Container(
  height: height,
  decoration: BoxDecoration(
    color: Colors.white,
    borderRadius: AppRadius.circular(height / 2),
  ),
  child: Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Icon(
        Icons.play_arrow_rounded,
        size: height * 0.5,
        color: AppColorScheme.accent,
      ),
      const SizedBox(width: 8),
      Container(
        width: 46,
        height: 9,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.82),
          borderRadius: AppRadius.circular(5),
        ),
      ),
    ],
  ),
);

/// One of the labelled circles the modern screen sets under Play.
Widget _circleAction({double size = 52}) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withValues(alpha: 0.5)),
      ),
    ),
    const SizedBox(height: 7),
    _textBar(size * 0.86, 7, _weak),
  ],
);

/// The scrim the bar layouts put between an image and the words on top of it.
Widget _bottomScrim({double stop = 0.45}) => DecoratedBox(
  decoration: BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [Colors.transparent, Color(0xCC000000)],
      stops: [stop, 1.0],
    ),
  ),
  child: const SizedBox.expand(),
);

Widget _dots({required int count, required int current, bool wide = true}) =>
    Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Container(
            width: i == current && wide ? 16 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: i == current
                  ? AppColorScheme.onSurface
                  : AppColorScheme.onSurface.withValues(alpha: 0.4),
              borderRadius: AppRadius.circular(3),
            ),
          ),
        ],
      ],
    );

// --- Home rows ---------------------------------------------------------------

/// The card sizes Home works out for itself, repeated here so the demo rows
/// come out the size the real ones do.
double get _platformScale => PlatformDetection.isTV ? 0.8 : 1.0;

double get _classicImageHeight =>
    PosterSize.medium.portraitHeight * _platformScale;

double get _modernImageHeight =>
    PosterSize.small.portraitHeight * 2 * _platformScale;

double get _modernMetadataBudget =>
    PlatformDetection.useMobileUi ? 50.0 : 175.0;

/// Enough cards to run off the right edge of any of the screens the demos are
/// drawn for, since a row that stops short reads as a short library.
const _rowCardCount = 14;

/// One row of Home, built from the real card so the two row styles are
/// compared as they are drawn, not as they are described.
///
/// Modern shows its first card focused where something always holds focus,
/// since the size and the metadata a focused card gains are the whole of what
/// the style is. A phone focuses a card only while it is being pressed, so the
/// demo leaves them all at rest there rather than showing a state the real
/// screen never sits in.
Widget _homeRow(
  SetupArtwork? art, {
  required bool modern,
  required int from,
  bool focusFirst = false,
}) {
  final imageHeight = modern ? _modernImageHeight : _classicImageHeight;
  final rowHeight = modern
      ? imageHeight + _modernMetadataBudget
      : imageHeight + 46;

  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Padding(
        padding: EdgeInsets.only(left: 20, bottom: modern ? 4 : 8),
        child: _textBar(132, 11, _strong),
      ),
      SizedBox(
        height: rowHeight,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.centerLeft,
            maxWidth: double.infinity,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(width: 20),
                for (var i = 0; i < _rowCardCount; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  _rowCard(
                    _nth(art, from + i),
                    imageHeight: imageHeight,
                    modern: modern,
                    focused:
                        modern &&
                        focusFirst &&
                        i == 0 &&
                        !PlatformDetection.useMobileUi,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

Widget _rowCard(
  MediaBarSlideItem? item, {
  required double imageHeight,
  required bool modern,
  required bool focused,
}) {
  final aspect = focused ? 16 / 9 : 2 / 3;
  return MediaCard(
    title: item?.title,
    subtitle: item == null ? null : _cardSubtitle(item, expanded: focused),
    imageUrl: focused ? item?.backdropUrl ?? item?.posterUrl : item?.posterUrl,
    width: imageHeight * aspect,
    aspectRatio: aspect,
    externalIsFocused: focused,
    cardFocusExpansion: !modern,
  );
}

String? _cardSubtitle(MediaBarSlideItem item, {required bool expanded}) {
  if (!expanded) return item.year?.toString();
  return [
    if (item.year != null) '${item.year}',
    if (item.officialRating != null) item.officialRating!,
    if (item.itemType != 'Series' && item.runtime != null)
      _runtime(item.runtime!),
  ].join('  •  ');
}

/// Home under whichever bar sits above it. Rows run off the right edge the way
/// they do on the real screen, and the last one is cut off by the bottom of
/// the screen rather than shrunk to fit.
Widget _homeRows(
  SetupArtwork? art, {
  required bool modern,
  required int rows,
  required int from,
  double topPadding = 16,
}) {
  return ClipRect(
    child: OverflowBox(
      alignment: Alignment.topLeft,
      maxHeight: double.infinity,
      child: Padding(
        padding: EdgeInsets.only(top: topPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < rows; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _homeRow(
                art,
                modern: modern,
                from: from + i * 5,
                focusFirst: i == 0,
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Classic packs more, smaller cards in. Modern shows fewer and larger ones,
/// and gives the focused card room for its title and metadata.
Widget homeRowsPreview({required bool modern, SetupArtwork? art}) =>
    _homeRows(art, modern: modern, rows: modern ? 2 : 3, from: 0);

// --- Media bar ---------------------------------------------------------------

/// The default bar: the backdrop across the whole screen, the logo up top and
/// an information panel along the bottom.
Widget _moonfinBar(SetupArtwork? art) {
  final isMobile = PlatformDetection.useMobileUi;
  return Stack(
    fit: StackFit.expand,
    children: [
      _backdrop(art),
      _bottomScrim(stop: 0.3),
      if (!isMobile)
        Positioned(
          top: 56,
          left: 40,
          child: _heroTitle(art, height: 120, width: 280),
        ),
      Positioned(
        left: isMobile ? 16 : 24,
        right: isMobile ? 16 : 24,
        bottom: isMobile ? 24 : 36,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isMobile) ...[
              _heroTitle(art, height: 70, width: 180),
              const SizedBox(height: 8),
            ],
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppColorScheme.scrim.withValues(alpha: 0.55),
                borderRadius: AppRadius.circular(16),
                border: Border.fromBorderSide(
                  ThemeRegistry.active.borders.cardBorder,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _metadataLine(art),
                  const SizedBox(height: 8),
                  _overview(art, maxLines: isMobile ? 2 : 3),
                ],
              ),
            ),
          ],
        ),
      ),
      Positioned(
        bottom: 8,
        left: 0,
        right: 0,
        child: Center(child: _dots(count: 5, current: 0, wide: false)),
      ),
    ],
  );
}

/// The MAKD bar: the same backdrop, but the words gathered into a column on
/// the left with the buttons under them.
Widget _makdBar(SetupArtwork? art) {
  final isMobile = PlatformDetection.useMobileUi;
  final canvas = SetupPreview.canvasSize;
  final contentWidth = isMobile
      ? canvas.width - 40
      : (canvas.width * 0.42).clamp(280.0, 560.0);

  return Stack(
    fit: StackFit.expand,
    children: [
      _backdrop(art),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              AppColorScheme.scrim.withValues(alpha: 0.78),
              AppColorScheme.scrim.withValues(alpha: 0.46),
              AppColorScheme.scrim.withValues(alpha: 0.06),
            ],
            stops: const [0.0, 0.46, 1.0],
          ),
        ),
        child: _bottomScrim(stop: 0.48),
      ),
      Positioned(
        left: isMobile ? 20 : 50,
        top: isMobile ? canvas.height * 0.3 : null,
        bottom: isMobile ? null : 150,
        child: _heroTitle(
          art,
          height: isMobile ? 90 : 190,
          width: isMobile ? canvas.width - 40 : 520,
        ),
      ),
      Positioned(
        left: isMobile ? 20 : 50,
        bottom: isMobile ? 40 : 30,
        width: contentWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _metadataLine(art),
            const SizedBox(height: 10),
            _overview(art, maxLines: isMobile ? 2 : 3, width: contentWidth),
            const SizedBox(height: 14),
            Row(
              children: [
                _playButton(),
                const SizedBox(width: 10),
                _secondaryButton(),
              ],
            ),
          ],
        ),
      ),
      if (!isMobile)
        Positioned(right: 20, bottom: 24, child: _dots(count: 5, current: 0)),
    ],
  );
}

/// The banner bar: a single wide card at the top of Home, with the rows
/// starting underneath it rather than behind it.
Widget _bannerBar(SetupArtwork? art) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: ClipRRect(
      borderRadius: AppRadius.circular(14),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _backdrop(art),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [Color(0xE6000000), Color(0x00000000)],
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _heroTitle(art, height: 56, width: 240),
                const SizedBox(height: 6),
                _metadataLine(art, fontSize: 12),
              ],
            ),
          ),
          Positioned(top: 12, right: 16, child: _dots(count: 5, current: 0)),
        ],
      ),
    ),
  );
}

/// Whether the real shelf and gallery layouts can be shown. They read the
/// active client for artwork of their own, so without one the demo falls back
/// to shapes rather than risking the wizard on a missing dependency.
bool get _canUseLiveLayouts => GetIt.instance.isRegistered<MediaServerClient>();

Widget _bookshelfBar(SetupArtwork? art) {
  final slides = art?.slides;
  if (slides == null || slides.length < 3 || !_canUseLiveLayouts) {
    return _shelfFallback(art);
  }
  return BookshelfLayout(
    items: slides,
    activeIndex: slides.length ~/ 2,
    onSelect: (_) {},
    onInfo: () {},
    detailFor: (_) => null,
  );
}

/// A shelf without the shelf: enough of the shape to show what the choice is,
/// for a library that hasn't finished scanning. Spines are counted out of the
/// room left over, the same way the real shelf counts them.
Widget _shelfFallback(SetupArtwork? art) {
  const spineWidth = 34.0;
  const gap = 10.0;

  return ColoredBox(
    color: const Color(0xFF1C100A),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final coverHeight = constraints.maxHeight * 0.68;
        final coverWidth = coverHeight * 2 / 3;
        final spineHeight = constraints.maxHeight * 0.58;
        final sideRoom = (constraints.maxWidth - 48 - coverWidth) / 2;
        final perSide = (sideRoom / (spineWidth + gap)).floor().clamp(0, 5);

        Widget spine() => Padding(
          padding: const EdgeInsets.symmetric(horizontal: gap / 2),
          child: SizedBox(
            width: spineWidth,
            height: spineHeight,
            child: ColoredBox(color: _placeholderFill),
          ),
        );

        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < perSide; i++) spine(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(
                width: coverWidth,
                height: coverHeight,
                child: _poster(_nth(art, 0)),
              ),
            ),
            for (var i = 0; i < perSide; i++) spine(),
          ],
        );
      },
    ),
  );
}

Widget _galleryBar(SetupArtwork? art) {
  final slides = art?.slides;
  if (slides == null || slides.length < 3) return _galleryFallback(art);

  // Portrait phones get the coverflow, everything else the panel wall, which
  // is the same split the real bar makes.
  final coverflow =
      PlatformDetection.useMobileUi &&
      SetupPreview.canvasSize.height > SetupPreview.canvasSize.width;
  if (coverflow) {
    return GalleryCoverflow(
      items: slides,
      activeIndex: 1,
      onSelect: (_) {},
      onInfo: () {},
      onPlay: () {},
    );
  }
  return GalleryLayout(
    items: slides,
    activeIndex: 1,
    onSelect: (_) {},
    onInfo: () {},
    detailFor: (_) => null,
  );
}

Widget _galleryFallback(SetupArtwork? art) {
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
    child: Row(
      children: [
        for (var i = 0; i < 5; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            flex: i == 1 ? 3 : 1,
            child: ClipRRect(
              borderRadius: AppRadius.circular(12),
              child: i == 1
                  ? _backdrop(art)
                  : ColoredBox(color: _placeholderFill),
            ),
          ),
        ],
      ],
    ),
  );
}

/// The top of Home under each media bar choice.
///
/// The bar is given the height Home gives it, which on anything but a phone is
/// the whole screen with the first row riding over the bottom of it. That
/// height is most of what separates these choices, so the demo has to keep it.
Widget mediaBarPreview(String mode, SetupArtwork? art) {
  final isMobile = PlatformDetection.useMobileUi;
  final canvas = SetupPreview.canvasSize;

  if (mode == UserPreferences.mediaBarModeOff) {
    return _homeRows(art, modern: false, rows: 4, from: 0, topPadding: 28);
  }

  if (mode == UserPreferences.mediaBarModeBanner) {
    final barHeight = PlatformDetection.isTV
        ? 320.0
        : (isMobile ? 200.0 : 240.0);
    return Column(
      children: [
        SizedBox(height: barHeight, child: _bannerBar(art)),
        Expanded(
          child: _homeRows(art, modern: false, rows: 3, from: 1, topPadding: 8),
        ),
      ],
    );
  }

  final bar = switch (mode) {
    UserPreferences.mediaBarModeMakd => _makdBar(art),
    UserPreferences.mediaBarModeBookshelf => _bookshelfBar(art),
    UserPreferences.mediaBarModeGallery => _galleryBar(art),
    _ => _moonfinBar(art),
  };

  if (isMobile) {
    final barHeight =
        canvas.height *
        (mode == UserPreferences.mediaBarModeMakd ? 0.46 : 0.55);
    return Column(
      children: [
        SizedBox(height: barHeight, child: bar),
        Expanded(
          child: _homeRows(art, modern: false, rows: 2, from: 1, topPadding: 8),
        ),
      ],
    );
  }

  // The bar has the screen to itself and the rows start under the fold, so
  // the demo keeps the bar whole and lets the first row show the top of
  // itself, which is all of it anybody sees before they scroll.
  return Column(
    children: [
      Expanded(child: bar),
      SizedBox(
        height: 120,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            maxHeight: double.infinity,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _homeRow(art, modern: false, from: 1),
            ),
          ),
        ),
      ),
    ],
  );
}

// --- Detail screen -----------------------------------------------------------

/// What opening a title looks like under each style.
///
/// Classic sets the words against the poster, one screen you scroll down.
/// Modern gives the backdrop the screen and files everything else under tabs.
Widget detailStylePreview({required bool modern, SetupArtwork? art}) {
  final isMobile = PlatformDetection.useMobileUi;
  if (modern) {
    return isMobile ? _modernDetailPortrait(art) : _modernDetailLandscape(art);
  }
  return isMobile ? _classicDetailPortrait(art) : _classicDetailLandscape(art);
}

Widget _detailBackdrop(SetupArtwork? art, {double dim = 0.55}) => Stack(
  fit: StackFit.expand,
  children: [
    _backdrop(art),
    ColoredBox(color: AppColorScheme.scrim.withValues(alpha: dim)),
  ],
);

Widget _actionRow({
  bool compact = false,
  bool centred = false,
  double radius = 8,
}) {
  final height = compact ? 34.0 : 38.0;
  return Row(
    mainAxisAlignment: centred
        ? MainAxisAlignment.center
        : MainAxisAlignment.start,
    mainAxisSize: centred ? MainAxisSize.max : MainAxisSize.min,
    children: [
      _playButton(
        width: compact ? 92.0 : 104.0,
        height: height,
        radius: radius,
      ),
      const SizedBox(width: 10),
      _secondaryButton(height: height, radius: radius),
      const SizedBox(width: 8),
      _secondaryButton(height: height, radius: radius),
      const SizedBox(width: 8),
      _secondaryButton(height: height, radius: radius),
    ],
  );
}

/// A strip of posters, which is how both styles show cast, seasons and the
/// rest of what sits under a title.
Widget _detailStrip(SetupArtwork? art, {required double height, int from = 4}) {
  return SizedBox(
    height: height,
    child: ClipRect(
      child: OverflowBox(
        alignment: Alignment.centerLeft,
        maxWidth: double.infinity,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < 8; i++) ...[
              if (i > 0) const SizedBox(width: 12),
              SizedBox(height: height, child: _poster(_nth(art, from + i))),
            ],
          ],
        ),
      ),
    ),
  );
}

Widget _classicDetailLandscape(SetupArtwork? art) {
  return Stack(
    fit: StackFit.expand,
    children: [
      _detailBackdrop(art),
      Padding(
        padding: const EdgeInsets.fromLTRB(48, 80, 48, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _heroTitle(art, height: 80, width: 350),
                      const SizedBox(height: 8),
                      _metadataLine(art),
                      const SizedBox(height: 8),
                      _overview(art, maxLines: 3),
                    ],
                  ),
                ),
                const SizedBox(width: 32),
                SizedBox(width: 165, height: 248, child: _poster(art?.hero)),
              ],
            ),
            const SizedBox(height: 20),
            _actionRow(centred: true),
            const SizedBox(height: 24),
            _textBar(120, 11, _strong),
            const SizedBox(height: 10),
            Expanded(child: _detailStrip(art, height: 180)),
          ],
        ),
      ),
    ],
  );
}

Widget _classicDetailPortrait(SetupArtwork? art) {
  return Stack(
    fit: StackFit.expand,
    children: [
      _detailBackdrop(art),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 60, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(width: 120, height: 180, child: _poster(art?.hero)),
            const SizedBox(height: 16),
            _heroTitle(art, height: 56, width: 240),
            const SizedBox(height: 8),
            _metadataLine(art, fontSize: 12),
            const SizedBox(height: 8),
            _overview(art, maxLines: 3, fontSize: 12),
            const SizedBox(height: 16),
            _actionRow(compact: true, centred: true),
            const SizedBox(height: 20),
            Align(
              alignment: Alignment.centerLeft,
              child: _textBar(110, 10, _strong),
            ),
            const SizedBox(height: 10),
            Expanded(child: _detailStrip(art, height: 150)),
          ],
        ),
      ),
    ],
  );
}

Widget _modernDetailLandscape(SetupArtwork? art) {
  return Stack(
    fit: StackFit.expand,
    children: [
      _detailBackdrop(art),
      Padding(
        padding: const EdgeInsets.fromLTRB(40, 60, 40, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 640,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _heroTitle(art, height: 96, width: 420),
                      const SizedBox(height: 10),
                      _metadataLine(art),
                      const SizedBox(height: 10),
                      _overview(art, maxLines: 3, width: 620),
                      const SizedBox(height: 16),
                      _actionRow(radius: 19),
                    ],
                  ),
                ),
                const Spacer(),
                // Up Next, the card the modern screen floats opposite the hero.
                SizedBox(
                  width: 320,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColorScheme.scrim.withValues(alpha: 0.5),
                      borderRadius: AppRadius.circular(14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _textBar(80, 9, _weak),
                        const SizedBox(height: 10),
                        AspectRatio(
                          aspectRatio: 16 / 9,
                          child: ClipRRect(
                            borderRadius: AppRadius.circular(8),
                            child: _backdrop(art),
                          ),
                        ),
                        const SizedBox(height: 10),
                        _textBar(180, 9, _strong),
                        const SizedBox(height: 6),
                        _textBar(120, 7, _weak),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                for (var i = 0; i < 4; i++) ...[
                  if (i > 0) const SizedBox(width: 24),
                  Column(
                    children: [
                      _textBar(i == 0 ? 74 : 62, 10, i == 0 ? _strong : _weak),
                      const SizedBox(height: 6),
                      Container(
                        width: i == 0 ? 74 : 0,
                        height: 2,
                        color: AppColorScheme.accent,
                      ),
                    ],
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            Expanded(child: _detailStrip(art, height: 200)),
          ],
        ),
      ),
    ],
  );
}

Widget _modernDetailPortrait(SetupArtwork? art) {
  return Stack(
    fit: StackFit.expand,
    children: [
      // The same full bleed backdrop the classic screen uses. Modern differs
      // in what it stacks on top, not in how it lights the picture.
      _detailBackdrop(art, dim: 0.45),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _heroTitle(art, height: 76, width: 300),
            const SizedBox(height: 10),
            _metadataLine(art, fontSize: 15),
            const SizedBox(height: 12),
            _ratingChips(),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: AppRadius.circular(10),
                border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
              ),
              child: _overview(art, maxLines: 4, fontSize: 14),
            ),
            const SizedBox(height: 18),
            _widePlayButton(),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [for (var i = 0; i < 5; i++) _circleAction()],
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    ],
  );
}

// --- Theme swatch ------------------------------------------------------------

/// A theme shown in its own colours rather than the current ones, the same way
/// the theme picker in settings shows them.
Widget themeSwatch(ThemeSpec spec, {double width = 96, double height = 56}) {
  final colors = spec.colors;
  return SizedBox(
    width: width,
    height: height,
    child: ClipRRect(
      borderRadius: AppRadius.circular(7),
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  colors.background,
                  colors.surface,
                  colors.accent,
                  colors.rangeProgress,
                ],
              ),
            ),
          ),
          Center(
            child: Container(
              height: height * 0.42,
              margin: EdgeInsets.symmetric(horizontal: width * 0.14),
              decoration: BoxDecoration(
                color: colors.scrim.withValues(alpha: 0.32),
                borderRadius: AppRadius.circular(999),
                border: Border.all(color: colors.accent.withValues(alpha: 0.8)),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
