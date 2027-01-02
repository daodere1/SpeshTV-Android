import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:jellyfin_preference/jellyfin_preference.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moonfin/data/models/aggregated_item.dart';
import 'package:moonfin/data/repositories/item_mutation_repository.dart';
import 'package:moonfin/data/repositories/mdblist_repository.dart';
import 'package:moonfin/data/repositories/tmdb_repository.dart';
import 'package:moonfin/data/services/plugin_sync_service.dart';
import 'package:moonfin/data/viewmodels/item_detail_view_model.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:server_core/server_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Client extends Mock implements MediaServerClient {}

class _ItemsApi extends Mock implements ItemsApi {}

class _PluginSyncService extends Mock implements PluginSyncService {}

void main() {
  late _Client client;
  late _ItemsApi itemsApi;

  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
    final store = PreferenceStore();
    await store.init();
    GetIt.instance.registerSingleton<UserPreferences>(UserPreferences(store));
    final pluginSync = _PluginSyncService();
    when(() => pluginSync.seerrAvailable).thenReturn(false);
    GetIt.instance.registerSingleton<PluginSyncService>(pluginSync);

    client = _Client();
    itemsApi = _ItemsApi();
    when(() => client.itemsApi).thenReturn(itemsApi);
    when(() => client.baseUrl).thenReturn('http://server');
  });

  tearDown(() => GetIt.instance.reset());

  ItemDetailViewModel createViewModel(String itemId) {
    final tmdb = TmdbRepository(client);
    return ItemDetailViewModel(
      itemId: itemId,
      client: client,
      mutations: ItemMutationRepository(client),
      mdbListRepository: MdbListRepository(client, tmdb),
      tmdbRepository: tmdb,
    );
  }

  test('shared detail model shares current season, caches browsed rows and rejects stale results', () async {
      var user = 'first';
      when(() => client.userId).thenAnswer((_) => user);
      when(() => itemsApi.getItem('episode', mediaSourceId: any(named: 'mediaSourceId')))
          .thenAnswer((_) async => {
        'Id': 'episode', 'Type': 'Episode', 'SeriesId': 'show', 'SeasonId': 's2',
      });
      final calls = <String?>[];
      when(() => itemsApi.getSeasons('show', fields: 'ChildCount,UserData'))
          .thenAnswer((_) async {
        calls.add('seasons');
        return {
          'Items': [
            for (final number in <int?>[null, 10, 2, 0, 1])
              {
                'Id': 's$number', 'Name': 'Arc', 'Type': 'Season',
                'SeriesId': 'show', 'IndexNumber': number,
              },
          ],
        };
      });
      final current = Completer<Map<String, dynamic>>();
      final later = Completer<Map<String, dynamic>>();
      when(() => itemsApi.getEpisodes('show',
          seasonId: any(named: 'seasonId'), fields: any(named: 'fields')))
          .thenAnswer((invocation) {
        final id = invocation.namedArguments[#seasonId] as String?;
        calls.add(id);
        return id == 's2' ? current.future : later.future;
      });
      final vm = createViewModel('episode');
      addTearDown(vm.dispose);
      await vm.load();
      await Future<void>.delayed(Duration.zero);
      expect(vm.seasons.map((s) => s.id), ['s0', 's1', 's2', 's10', 'snull']);
      final season = vm.seasons[2];
      final open = vm.refreshBrowsedSeason(season);
      expect(calls, ['seasons', 's2']);
      current.complete({
        'Items': [
          {'Id': 'episode', 'Type': 'Episode', 'SeasonId': 's2'},
        ],
      });
      expect((await open).single.id, 'episode');
      expect((await vm.browseSeasonEpisodes(season)).single.id, 'episode');
      final other = vm.seasons[3];
      final pending = vm.refreshBrowsedSeason(other);
      user = 'second';
      later.complete({
        'Items': [
          {'Id': 'private', 'Type': 'Episode', 'SeasonId': 's10'},
        ],
      });
      expect(await pending, isEmpty);
      expect(vm.cachedBrowsedSeason(other), isNull);
      expect(calls, ['seasons', 's2', 's10']);
    });
}
