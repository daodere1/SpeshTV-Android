import 'package:dio/dio.dart';
import 'package:server_jellyfin/src/api/jellyfin_items_api.dart';
import 'package:test/test.dart';

class _FakeServer extends Interceptor {
  _FakeServer(this.handle);

  final void Function(RequestOptions options, RequestInterceptorHandler handler)
  handle;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) =>
      handle(options, handler);
}

void main() {
  group('Android library and Home', () {
    final requests = <RequestOptions>[];
    var user = '11111111111111111111111111111111';
    var status = 200;
    var switchProfile = false;
    late JellyfinItemsApi api;
    setUp(() {
      requests.clear();
      status = 200;
      switchProfile = false;
      user = '11111111111111111111111111111111';
      final dio = Dio()..interceptors.add(_FakeServer((o, handler) {
        requests.add(o);
        if (switchProfile) user = '22222222222222222222222222222222';
        if (o.path == '/Spesh/NextUp' && status != 200) {
          handler.reject(DioException(requestOptions: o,
              response: Response(requestOptions: o, statusCode: status)));
          return;
        }
        handler.resolve(Response(requestOptions: o, data: <String, dynamic>{
          'Items': List.generate(45, (i) => {'Id': i}),
          if (o.path == '/Items/Filters') 'AudioLanguages': [' eng ', 'ENG'],
          if (o.path == '/Items/Filters2') 'SubtitleLanguages': [
            {'Name': 'Japanese', 'Value': 'jpn'}
          ],
        }));
      }));
      api = JellyfinItemsApi(dio, () => user);
    });
    test('mixed facet formats, scoped paging and reset', () async {
      final facets = await api.getQueryFilters(parentId: 'library');
      expect(facets.audioLanguages.single.value, 'eng');
      expect(facets.subtitleLanguages.single.name, 'Japanese');
      await api.getItems(parentId: 'library', startIndex: 25,
          audioLanguages: ['eng', 'spa'], subtitleLanguages: ['jpn']);
      expect(requests.last.path, '/Items');
      expect(requests.last.queryParameters, containsPair('UserId', user));
      expect(requests.last.queryParameters['AudioLanguages'], 'eng,spa');
      expect(requests.last.queryParameters['SubtitleLanguages'], 'jpn');
      expect(requests.last.queryParameters['StartIndex'], 25);
      await api.getItems(audioLanguages: [], subtitleLanguages: []);
      expect(requests.last.path, '/Users/$user/Items');
    });
    if (const bool.fromEnvironment('SPESHMEDIA_CLIENT')) {
      Future<Map<String, dynamic>> home(int limit, {int offset = 0, String? parent, int days = 365}) =>
          api.getNextUp(limit: limit, startIndex: offset, parentId: parent,
              imageTypeLimit: 1, enableResumable: false,
              nextUpDateCutoff: DateTime.now().subtract(Duration(days: days)));
      test('Home and multi-server pages use only Core parameters', () async {
        for (final limit in [15, 30, 45]) {
          final data = await home(limit);
          expect(requests.last.path, '/Spesh/NextUp');
          expect(requests.last.queryParameters, {'UserId': user, 'Limit': limit == 15 ? 15 : 45});
          expect(data['Items'], hasLength(limit));
          expect(data['TotalRecordCount'], 0);
        }
        await home(15, offset: 15);
        await home(15, parent: 'library');
        await home(15, days: 90);
        expect(requests.skip(3).every((o) => o.path == '/Shows/NextUp'), isTrue);
      });
      test('fallback only for unavailable Core', () async {
        status = 404;
        await home(15);
        expect(requests.last.path, '/Shows/NextUp');
        status = 403;
        await expectLater(home(15), throwsA(isA<DioException>()));
        expect(requests, hasLength(3));
      });
      test('discard late profile response', () async {
        switchProfile = true;
        await expectLater(home(15), throwsStateError);
        expect(requests, hasLength(1));
      });
    }
  });
  test('discovery IDs do not request Jellyfin theme media', () async {
    var requests = 0;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          requests++;
          handler.resolve(
            Response(requestOptions: options, data: <String, dynamic>{}),
          );
        }),
      );
    final result = await JellyfinItemsApi(
      dio,
      () => 'user-1',
    ).getThemeMedia('tmdb:movie:1236045');
    expect(requests, 0);
    expect(result['ThemeSongsResult']['Items'], isEmpty);
    expect(result['ThemeVideosResult']['Items'], isEmpty);
  });

  test(
    'genres extends timeout and caches only matching user queries',
    () async {
      var requests = 0;
      var user = 'one';
      final dio = Dio()
        ..interceptors.add(
          _FakeServer((options, handler) {
            requests++;
            expect(options.receiveTimeout, const Duration(seconds: 60));
            expect(options.queryParameters['IncludeItemTypes'], 'Movie,Series');
            handler.resolve(
              Response(
                requestOptions: options,
                data: <String, dynamic>{'Items': [], 'TotalRecordCount': 0},
              ),
            );
          }),
        );
      final api = JellyfinItemsApi(dio, () => user);
      await api.getGenres(includeItemTypes: ['Movie', 'Series']);
      await api.getGenres(includeItemTypes: ['Movie', 'Series']);
      expect(requests, 1);
      user = 'two';
      await api.getGenres(includeItemTypes: ['Movie', 'Series']);
      await api.getGenres(
        parentId: 'library',
        includeItemTypes: ['Movie', 'Series'],
      );
      expect(requests, 3);
    },
  );

  test('failed genres request can be retried', () async {
    var requests = 0;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          requests++;
          if (requests == 1) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.receiveTimeout,
              ),
            );
          } else {
            handler.resolve(
              Response(
                requestOptions: options,
                data: <String, dynamic>{'Items': []},
              ),
            );
          }
        }),
      );
    final api = JellyfinItemsApi(dio, () => 'one');
    await expectLater(api.getGenres(), throwsA(isA<DioException>()));
    await api.getGenres();
    expect(requests, 2);
  });

  test('concurrent genres requests share one fetch', () async {
    var requests = 0;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) async {
          requests++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          handler.resolve(
            Response(
              requestOptions: options,
              data: <String, dynamic>{'Items': []},
            ),
          );
        }),
      );
    final api = JellyfinItemsApi(dio, () => 'one');
    final first = api.getGenres();
    final second = api.getGenres();
    await first;
    await second;
    expect(requests, 1);
  });
  test('item details request UserData', () async {
    RequestOptions? request;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          request = options;
          handler.resolve(
            Response(requestOptions: options, data: <String, dynamic>{}),
          );
        }),
      );

    await JellyfinItemsApi(dio, () => 'user-1').getItem('movie-1');

    expect(request?.method, 'GET');
    expect(request?.path, '/Users/user-1/Items/movie-1');
    expect(request?.queryParameters['Fields'], contains('UserData'));
    for (final field in [
      'ProviderIds',
      'Studios',
      'Taglines',
      'OriginalTitle',
      'RemoteTrailers',
    ]) {
      expect(request?.queryParameters['Fields'], contains(field));
    }
  });

  test('episodes include the current user and requested metadata', () async {
    RequestOptions? request;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          request = options;
          handler.resolve(
            Response(
              requestOptions: options,
              data: <String, dynamic>{'Items': []},
            ),
          );
        }),
      );
    await JellyfinItemsApi(
      dio,
      () => 'user-1',
    ).getEpisodes('series-1', seasonId: 'season-1', fields: 'Overview,People');
    expect(request?.path, '/Shows/series-1/Episodes');
    expect(request?.queryParameters['UserId'], 'user-1');
    expect(request?.queryParameters['SeasonId'], 'season-1');
    expect(request?.queryParameters['Fields'], 'Overview,People');
  });

  test('resume items page through StartIndex', () async {
    RequestOptions? request;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          request = options;
          handler.resolve(
            Response(requestOptions: options, data: <String, dynamic>{}),
          );
        }),
      );

    await JellyfinItemsApi(
      dio,
      () => 'user-1',
    ).getResumeItems(startIndex: 30, limit: 15);

    expect(request?.path, const bool.fromEnvironment('SPESHMEDIA_CLIENT') ? '/Users/user-1/Items/Resume' : '/UserItems/Resume');
    expect(request?.queryParameters['StartIndex'], 30);
    expect(request?.queryParameters['Limit'], 15);
  });

  test('resume items send MediaTypes instead of a type list', () async {
    RequestOptions? request;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          request = options;
          handler.resolve(
            Response(requestOptions: options, data: <String, dynamic>{}),
          );
        }),
      );

    await JellyfinItemsApi(
      dio,
      () => 'user-1',
    ).getResumeItems(mediaTypes: 'Video', limit: 12);

    expect(request?.path, const bool.fromEnvironment('SPESHMEDIA_CLIENT') ? '/Users/user-1/Items/Resume' : '/UserItems/Resume');
    expect(request?.queryParameters['MediaTypes'], 'Video');
    expect(request?.queryParameters.containsKey('IncludeItemTypes'), isFalse);
  });

  test('next up pages through StartIndex', () async {
    RequestOptions? request;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          request = options;
          handler.resolve(
            Response(requestOptions: options, data: <String, dynamic>{}),
          );
        }),
      );

    await JellyfinItemsApi(dio, () => 'user-1').getNextUp(startIndex: 15);

    expect(request?.path, '/Shows/NextUp');
    expect(request?.queryParameters['StartIndex'], 15);
  });

  test('an unpaged request sends no StartIndex', () async {
    RequestOptions? request;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          request = options;
          handler.resolve(
            Response(requestOptions: options, data: <String, dynamic>{}),
          );
        }),
      );

    await JellyfinItemsApi(dio, () => 'user-1').getResumeItems(limit: 15);

    expect(request?.queryParameters.containsKey('StartIndex'), isFalse);
  });

  test('seasons ask for the child count', () async {
    RequestOptions? request;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          request = options;
          handler.resolve(
            Response(requestOptions: options, data: <String, dynamic>{}),
          );
        }),
      );

    await JellyfinItemsApi(
      dio,
      () => 'user-1',
    ).getSeasons('series-1', fields: 'ChildCount');

    expect(request?.path, '/Shows/series-1/Seasons');
    expect(request?.queryParameters['Fields'], 'ChildCount');
    expect(request?.queryParameters['UserId'], 'user-1');
  });

  test('seasons send no Fields when none are asked for', () async {
    RequestOptions? request;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          request = options;
          handler.resolve(
            Response(requestOptions: options, data: <String, dynamic>{}),
          );
        }),
      );

    await JellyfinItemsApi(dio, () => 'user-1').getSeasons('series-1');

    expect(request?.queryParameters.containsKey('Fields'), isFalse);
    expect(request?.queryParameters['UserId'], 'user-1');
  });

  test('collection removal deletes with the joined Ids param', () async {
    RequestOptions? request;
    final dio = Dio()
      ..interceptors.add(
        _FakeServer((options, handler) {
          request = options;
          handler.resolve(
            Response(requestOptions: options, data: <String, dynamic>{}),
          );
        }),
      );

    await JellyfinItemsApi(
      dio,
      () => 'user-1',
    ).removeFromCollection('boxset-1', ['a', 'b']);

    expect(request?.method, 'DELETE');
    expect(request?.path, '/Collections/boxset-1/Items');
    expect(request?.queryParameters['Ids'], 'a,b');
  });

  test(
    'getLatestItems requests /Users/\$userId/Items/Latest when userId is present',
    () async {
      RequestOptions? request;
      final dio = Dio()
        ..interceptors.add(
          _FakeServer((options, handler) {
            request = options;
            handler.resolve(
              Response(requestOptions: options, data: <dynamic>[]),
            );
          }),
        );

      await JellyfinItemsApi(
        dio,
        () => 'user-1',
      ).getLatestItems(includeItemTypes: ['Movie']);

      expect(request?.method, 'GET');
      expect(request?.path, '/Users/user-1/Items/Latest');
      expect(request?.queryParameters['IncludeItemTypes'], 'Movie');
    },
  );

  test(
    'getLatestItems falls back to /Items/Latest when userId is empty',
    () async {
      RequestOptions? request;
      final dio = Dio()
        ..interceptors.add(
          _FakeServer((options, handler) {
            request = options;
            handler.resolve(
              Response(requestOptions: options, data: <dynamic>[]),
            );
          }),
        );

      await JellyfinItemsApi(
        dio,
        () => '',
      ).getLatestItems(includeItemTypes: ['Movie']);

      expect(request?.method, 'GET');
      expect(request?.path, '/Items/Latest');
    },
  );
  for (final type in ['Video', 'Audio']) {
    test(
      '$type Resume is explicitly scoped and bypasses history caches',
      () async {
        final captured = <RequestOptions>[];
        final dio = Dio(BaseOptions(headers: {'X-Test-Session': 'unchanged'}))
          ..interceptors.add(
            _FakeServer((o, h) {
              captured.add(o);
              h.resolve(
                Response(
                  requestOptions: o,
                  data: <String, dynamic>{'Items': []},
                ),
              );
            }),
          );
        var activeUser = 'profile-two';
        final api = JellyfinItemsApi(dio, () => activeUser);
        await api.getResumeItems(mediaTypes: type, startIndex: 15, limit: 12);
        activeUser = 'original';
        await api.getResumeItems(mediaTypes: type);
        expect(captured.first.queryParameters['UserId'], 'profile-two');
        expect(captured.last.queryParameters['UserId'], 'original');
        expect(captured.first.queryParameters['StartIndex'], 15);
        expect(captured.first.queryParameters['MediaTypes'], type);
        for (final o in captured) {
          expect(o.headers['Cache-Control'], contains('no-store'));
          expect(o.headers['X-Test-Session'], 'unchanged');
          expect(o.queryParameters.containsKey('MinResumePct'), false);
        }
        dio.close();
      },
    );
  }
  test(
    'missing selected identity fails closed before querying history',
    () async {
      final dio = Dio();
      await expectLater(
        JellyfinItemsApi(dio, () => '').getResumeItems(),
        throwsStateError,
      );
      dio.close();
    },
  );
}
