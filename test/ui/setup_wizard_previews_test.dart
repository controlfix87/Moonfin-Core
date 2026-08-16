import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/media_bar_slide_item.dart';
import 'package:moonfin/ui/screens/setup/setup_wizard_previews.dart';

MediaBarSlideItem _item(String title, int year) => MediaBarSlideItem(
  itemId: title,
  serverId: 'srv',
  title: title,
  year: year,
  officialRating: 'PG',
  overview: 'Something happens, and then something else happens after it.',
  itemType: 'Movie',
);

final _art = SetupArtwork(
  slides: [
    for (final (i, name) in const [
      'Alpha',
      'Bravo',
      'Charlie',
      'Delta',
      'Echo',
      'Foxtrot',
      'Golf',
      'Hotel',
      'India',
      'Juliett',
    ].indexed)
      _item(name, 2000 + i),
  ],
);

/// Sized the way the wizard shows a demo, so an overflow lands here rather
/// than on a device.
Future<void> _pump(WidgetTester tester, Widget demo) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 900,
            height: 520,
            child: SetupPreview(child: demo),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('modern home rows label their cards on a phone', (tester) async {
    // Android reads as a phone form factor, which is the smaller canvas and
    // the tighter metadata budget the demo is squeezed into there. The
    // override has to be cleared inside the body or the harness objects.
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await _pump(tester, homeRowsPreview(modern: true, art: _art));

      expect(find.text('Alpha'), findsWidgets);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('modern home rows label their cards', (tester) async {
    await _pump(tester, homeRowsPreview(modern: true, art: _art));

    expect(find.text('Alpha'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  // A phone only focuses a card while it is held, so the demo must not sit
  // there with one expanded. The expanded card is the only one drawn from a
  // backdrop, so its absence is what tells the two states apart.
  testWidgets('a phone draws the modern rows with nothing expanded', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await _pump(tester, homeRowsPreview(modern: true, art: _art));
      final phone = tester.widgetList<AspectRatio>(find.byType(AspectRatio));
      expect(
        phone.every((r) => r.aspectRatio < 1),
        isTrue,
        reason: 'every card should still be a portrait poster',
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('every media bar demo lays out without overflowing', (
    tester,
  ) async {
    for (final mode in [
      'moonfin',
      'makd',
      'bookshelf',
      'gallery',
      'banner',
      'off',
    ]) {
      await _pump(tester, mediaBarPreview(mode, _art));
      expect(tester.takeException(), isNull, reason: mode);
    }
  });

  testWidgets('both detail demos lay out without overflowing', (tester) async {
    for (final modern in [false, true]) {
      await _pump(tester, detailStylePreview(modern: modern, art: _art));
      expect(tester.takeException(), isNull, reason: 'modern: $modern');
    }
  });

  // The portrait layouts only exist on a phone, so the widescreen run above
  // never reaches them.
  testWidgets('both detail demos lay out on a phone', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      for (final modern in [false, true]) {
        await _pump(tester, detailStylePreview(modern: modern, art: _art));
        expect(tester.takeException(), isNull, reason: 'modern: $modern');
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('an empty library still draws every demo', (tester) async {
    await _pump(tester, homeRowsPreview(modern: true, art: null));
    expect(tester.takeException(), isNull);

    await _pump(tester, detailStylePreview(modern: true, art: null));
    expect(tester.takeException(), isNull);
  });
}
