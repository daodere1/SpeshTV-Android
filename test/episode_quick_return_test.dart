import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/services/user_data_sync.dart';
import 'package:moonfin/ui/screens/detail/episode_quick_return.dart';

void main() {
  const scope = (
    server: 'a', user: 'u', profile: 'p', session: 's',
    episode: 'quick-return-episode', season: 'season',
  );
  final cache = EpisodeQuickReturn();
  AggregatedItem episode(String name) => AggregatedItem(
    id: scope.episode,
    serverId: scope.server,
    rawData: {
      'Type': 'Episode', 'Name': name, 'AccessToken': 'secret',
      'UserData': {'PlaybackPositionTicks': 500},
    },
  );
  tearDown(cache.clear);
  tearDown(userDataSync.reset);

  test('times 100 warm episode and card position restores', () {
    const position = (cardId: 'season-23', offset: 1179.0);
    cache.remember(scope, episode('One Piece'), cache.generation, position: position);
    final timer = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      final state = EpisodeQuickReturnState();
      expect(cache.read(scope, state: state)?.name, 'One Piece');
      expect(state.restored, position);
    }
    timer.stop();
    debugPrint('100 warm metadata and position restores: ${timer.elapsedMicroseconds} us');
  });

  testWidgets('detached snapshot expires after fifteen seconds', (tester) async {
    cache.remember(scope, episode('Original'), cache.generation);
    final restored = cache.read(scope)!;
    expect(restored.rawData.containsKey('AccessToken'), isFalse);
    restored.rawData['Name'] = 'Changed';
    expect(cache.read(scope)!.name, 'Original');
    await tester.pump(EpisodeQuickReturn.lifetime);
    expect(cache.read(scope), isNull);
  });

  test('rejects oversized metadata, different profiles and late writes', () {
    cache.remember(scope, episode('界' * 30000), cache.generation);
    expect(cache.read(scope), isNull);
    final old = cache.generation;
    cache.remember(scope, episode('New'), old);
    cache.remember(scope, episode('Old'), old);
    expect(cache.read(scope)!.name, 'New');
    expect(cache.read((
      server: scope.server, user: scope.user, profile: 'other',
      session: scope.session, episode: scope.episode, season: scope.season,
    )), isNull);
    userDataSync.publish(scope.episode, {'PlaybackPositionTicks': 800});
    expect(cache.read(scope), isNull);
  });
}
