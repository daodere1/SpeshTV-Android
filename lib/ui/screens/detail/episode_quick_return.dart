import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';

import '../../../data/models/aggregated_item.dart';
import '../../../data/services/user_data_sync.dart';

typedef EpisodeScope = ({
  String server,
  String user,
  String profile,
  String session,
  String episode,
  String? season,
});

String episodeSessionDigest(String token) =>
    sha256.convert(utf8.encode(token)).toString();

typedef EpisodeCardPosition = ({String cardId, double offset});

// Opening the season dialog also covers the details route. Only a full
// page transition (including playback) should invalidate a pending capture.
class EpisodePageObserver with RouteAware {
  @override
  void didPushNext() => EpisodeQuickReturn.shared.clear();
}

class EpisodeQuickReturnState {
  EpisodeCardPosition? restored;
  EpisodeCardPosition? current;

  void save({required String cardId, required double offset}) {
    if (cardId.isEmpty || cardId.length > 256 || !offset.isFinite ||
        offset < 0 || cardId.contains('://') || cardId.contains('?')) return;
    current = (cardId: cardId, offset: offset);
  }
}

class EpisodeQuickReturnScope extends InheritedWidget {
  const EpisodeQuickReturnScope({super.key, required this.state, required super.child});
  final EpisodeQuickReturnState state;

  static EpisodeQuickReturnState? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<EpisodeQuickReturnScope>()?.state;

  @override
  bool updateShouldNotify(EpisodeQuickReturnScope oldWidget) =>
      state != oldWidget.state;
}

/// One detached, credential-free snapshot. Never retain a route or its model.
class EpisodeQuickReturn {
  static final shared = EpisodeQuickReturn();
  static const lifetime = Duration(seconds: 15);
  static const maxBytes = 64 * 1024;
  Timer? _expiry;
  EpisodeScope? _scope;
  String? _snapshot;
  EpisodeCardPosition? _position;
  int _generation = 0;
  int get generation => _generation;

  void clear() {
    _generation++;
    _expiry?.cancel();
    _expiry = null;
    userDataSync.removeListener(clear);
    _scope = null;
    _snapshot = null;
    _position = null;
  }

  void remember(EpisodeScope scope, AggregatedItem item, int generation,
      {EpisodeCardPosition? position}) {
    if (generation != _generation || item.type != 'Episode' ||
        item.id != scope.episode || item.serverId != scope.server ||
        item.rawData['IsVirtual'] == true || item.rawData['IsMissing'] == true ||
        item.rawData['LocationType'] == 'Virtual') return;
    clear();
    final data = item.rawData;
    final snapshot = jsonEncode({
      for (final key in const ['Name', 'SeriesName', 'Overview', 'Type',
        'IndexNumber', 'ParentIndexNumber', 'OfficialRating', 'SeriesId',
        'SeasonId', 'RunTimeTicks', 'CustomRating', 'CommunityRating'])
        if (data[key] is String || data[key] is num) key: data[key],
      'Id': item.id,
      'UserData': {
        if (data['UserData'] is Map)
          for (final key in const ['PlaybackPositionTicks', 'Played', 'PlayCount', 'IsFavorite'])
            if (data['UserData'][key] is num || data['UserData'][key] is bool)
              key: data['UserData'][key],
      },
    });
    final positionBytes = position == null ? 0 : utf8.encode(position.cardId).length + 8;
    if (utf8.encode(snapshot).length + positionBytes > maxBytes) return;
    _position = position;
    _scope = scope;
    _snapshot = snapshot;
    userDataSync.addListener(clear);
    _expiry = Timer(lifetime, clear);
  }

  AggregatedItem? read(EpisodeScope scope, {EpisodeQuickReturnState? state}) {
    if (_scope != scope || _snapshot == null) return null;
    final item = AggregatedItem(
      id: scope.episode,
      serverId: scope.server,
      rawData: jsonDecode(_snapshot!) as Map<String, dynamic>,
    );
    final current = userDataSync.apply(item);
    if (current.playbackPosition != item.playbackPosition ||
        current.rawData['UserData']?['Played'] != item.rawData['UserData']?['Played']) {
      clear();
      return null;
    }
    state?.restored = _position;
    return item;
  }
}
