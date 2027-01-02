import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/ui/screens/detail/spotlight/widgets/spotlight_modal_grids.dart';
import 'package:moonfin/ui/screens/detail/spotlight/widgets/spotlight_section_modal.dart';
import 'package:moonfin/ui/widgets/media_card.dart';
import 'package:moonfin/ui/widgets/overlay_sheet.dart';
import 'package:moonfin/util/platform_detection.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Images extends Mock implements ImageApi {}

void main() {
  for (final tv in [false, true]) {
    final platform = tv ? 'TV' : 'mobile';
    testWidgets('$platform retains 23 season posters through overlay, resize and Back',
        (tester) async {
      PlatformDetection.setTvMode(tv);
      addTearDown(() {
        PlatformDetection.setTvMode(false);
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        while (DialogBackSuppressor.consume()) {}
      });
      tester.view.devicePixelRatio = 1;
      final original = tv ? const Size(1920, 1080) : const Size(430, 900);
      tester.view.physicalSize = original;
      SharedPreferences.setMockInitialValues({});
      final store = PreferenceStore();
      await store.init();
      final prefs = UserPreferences(store);
      final images = _Images();
      final seasons = [
        for (var i = 1; i <= 23; i++)
          AggregatedItem(
            id: 's$i',
            serverId: 'server',
            rawData: {
              'Id': 's$i',
              'Type': 'Season',
              'Name': 'Season $i',
              'IndexNumber': i,
            },
          ),
      ];

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => SpotlightSectionModal.show<void>(
                context,
                title: 'Seasons',
                sections: [
                  SpotlightModalSection(
                    count: seasons.length,
                    builder: (modal, first) => SpotlightMediaGridSection(
                      items: seasons,
                      imageApi: images,
                      prefs: prefs,
                      firstFocusNode: first,
                      currentItemId: 's1',
                      onItemTap: (season) => SpotlightSectionModal.show<void>(
                        modal,
                        title: 'Episodes',
                        showBack: true,
                        sections: [
                          SpotlightModalSection(
                            builder: (_, _) => Text('Episode in ${season.id}'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              child: const Text('Browse'),
            ),
          ),
        ),
      ));
      final cold = Stopwatch()..start();
      await tester.tap(find.text('Browse'));
      await tester.pumpAndSettle();
      cold.stop();

      Map<Key?, Element> posters() => {
        for (final element in find.byType(MediaCard, skipOffstage: false).evaluate())
          element.widget.key: element,
      };
      final before = posters();
      expect(before, hasLength(23));
      void checkRetention(String stage) {
        final after = posters();
        final retained = before.entries
            .where((entry) => identical(entry.value, after[entry.key]))
            .length;
        debugPrint('$platform $stage retained $retained/23 season poster elements');
        expect(retained, 23, reason: stage);
      }

      await tester.tap(find.byType(MediaCard).first);
      await tester.pumpAndSettle();
      expect(find.text('Episode in s1'), findsOneWidget);
      checkRetention('overlay');
      tester.view.physicalSize = tv ? const Size(1280, 720) : const Size(900, 430);
      await tester.pumpAndSettle();
      checkRetention('resize');
      final back = Stopwatch()..start();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      back.stop();
      expect(find.text('Episode in s1'), findsNothing);
      expect(find.text('Seasons'), findsOneWidget);
      checkRetention('Back');
      tester.view.physicalSize = original;
      await tester.pumpAndSettle();
      checkRetention('restored size');
      final repeats = <int>[];
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byType(MediaCard).first);
        await tester.pumpAndSettle();
        final timer = Stopwatch()..start();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        repeats.add(timer.elapsedMicroseconds);
        checkRetention('repeat $i');
      }
      debugPrint('$platform widget harness us: initial picker ${cold.elapsedMicroseconds}, '
          'resized Back ${back.elapsedMicroseconds}, repeated Back $repeats');
    });
  }
}
