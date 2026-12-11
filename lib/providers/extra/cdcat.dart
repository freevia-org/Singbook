import 'dart:convert';

import '../../domain/edition_identity.dart';
import '../../domain/models.dart' show JsonMap;
import '../provider.dart';
import 'common.dart' show PacedQueue, normalized, strictObject;

/// Experimental catalog-only adapter. CDCat track IDs identify release tracks,
/// not independently verified recordings. No artwork or lyrics are retained.
class CdcatProvider implements LyricsProvider, ContextualLyricsSearch {
  CdcatProvider(
    this.transport, {
    Duration interval = const Duration(seconds: 1),
  }) : _queue = PacedQueue(interval);
  final ProviderTransport transport;
  final PacedQueue _queue;
  static const _host = 'api.cdcat.net';
  @override
  final definition = const ProviderDefinition(
    id: 'cdcat',
    name: 'CDCat',
    capabilities: {'catalog', 'metadata'},
    accessMode: 'publicApi',
    enabledByDefault: false,
    website: 'https://cdcat.net/',
  );

  Future<JsonMap> _get(
    String path,
    Map<String, String> query,
    CancellationToken? cancel,
  ) async {
    final text = await _queue.run(
      () => transport.getText(
        Uri.https(_host, path, query),
        cancel: cancel,
        maxBytes: 512 * 1024,
        allowedHosts: {_host},
      ),
      cancel,
    );
    try {
      final root = strictObject(jsonDecode(text));
      if (root['success'] != true) {
        throw const ProviderException('invalid_response');
      }
      return strictObject(root['data']);
    } on FormatException {
      throw const ProviderException('invalid_response');
    }
  }

  String _id(Object? value) {
    final id = value is int ? '$value' : value;
    if (id is! String || !RegExp(r'^[1-9][0-9]{0,9}$').hasMatch(id)) {
      throw const ProviderException('invalid_selection');
    }
    return id;
  }

  String _text(Object? value) {
    if (value is! String ||
        value.trim().isEmpty ||
        value.length > 500 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      throw const ProviderException('invalid_response');
    }
    return value.trim();
  }

  Future<SongCandidate> _detail(String id, CancellationToken? cancel) async {
    final data = await _get('/v1/tracks/$id', {}, cancel);
    if (_id(data['id']) != id || data['is_pending'] == true) {
      throw const ProviderException('identity_mismatch');
    }
    final title = _text(data['title']);
    final credits = data['credits'];
    if (credits is! List || credits.length > 100) {
      throw const ProviderException('invalid_response');
    }
    final names = <String, String>{};
    final retained = <JsonMap>[];
    for (final entry in credits) {
      final c = strictObject(entry);
      final role = c['role'];
      if (role is! String ||
          !const {
            'artist',
            'vocals',
            'composer',
            'lyricist',
            'arranger',
          }.contains(role)) {
        continue;
      }
      final artist = strictObject(c['artist']);
      final name = _text(artist['name']);
      retained.add({'role': role, 'name': name});
      if (role == 'artist' || role == 'vocals') {
        final artistId = artist['id'];
        final key = artistId == null ? 'name:$name' : 'id:${_id(artistId)}';
        final existing = names[key];
        if (existing != null && existing != name) {
          throw const ProviderException('identity_mismatch');
        }
        names[key] = name;
      }
    }
    // Do not turn instrumentalists, album publishers, or query text into singers.
    if (names.length != 1) throw const ProviderException('identity_mismatch');
    final album = data['album'] is Map
        ? strictObject(data['album'])
        : <String, dynamic>{};
    final albumTitle = album['title'] is String ? _text(album['title']) : null;
    final duration = data['duration'];
    if (duration != null &&
        (duration is! num ||
            !duration.isFinite ||
            duration <= 0 ||
            duration > 86400)) {
      throw const ProviderException('invalid_response');
    }
    final metadata = <String, dynamic>{
      'identityScope': 'releaseTrack',
      'metadataOnly': true,
      'cdcat': {
        'trackId': id,
        'credits': retained,
        if (data['album_id'] is int) 'albumId': data['album_id'],
      },
    };
    return SongCandidate(
      providerId: definition.id,
      id: id,
      title: title,
      artist: names.values.single,
      album: albumTitle,
      durationSeconds: (duration as num?)?.toDouble(),
      url: 'https://$_host/v1/tracks/$id',
      metadata: metadata,
    );
  }

  @override
  Future<List<SongCandidate>> search(
    String query, {
    CancellationToken? cancel,
  }) => _search(query, cancel: cancel, allowFallback: true);

  Future<List<SongCandidate>> _search(
    String query, {
    CancellationToken? cancel,
    required bool allowFallback,
  }) async {
    if (query.trim().isEmpty || query.length > 500) return [];
    final trimmed = query.trim();
    Future<List<dynamic>> rowsFor(String term) async {
      final data = await _get('/v1/search', {
        'q': term,
        'type': 'track',
        'per_page': '5',
      }, cancel);
      final rows = data['results'];
      if (rows is! List || rows.length > 5) {
        throw const ProviderException('invalid_response');
      }
      return rows;
    }

    final rows = await rowsFor(trimmed);
    final result = <SongCandidate>[];
    final checkedIds = <String>{};
    Future<void> collect(List<dynamic> rows, {String? titleQuery}) async {
      for (final value in rows) {
        final row = strictObject(value);
        if (row['type'] != 'track' || row['is_pending'] == true) continue;
        final rowTitle = _text(row['title']);
        if (titleQuery != null &&
            normalized(rowTitle) != normalized(titleQuery)) {
          continue;
        }
        final id = _id(row['id']);
        if (!checkedIds.add(id) || checkedIds.length > 5) continue;
        try {
          final c = await _detail(id, cancel);
          if (normalized(rowTitle) == normalized(c.title) &&
              (titleQuery == null ||
                  normalized(trimmed) ==
                      normalized('${c.title} ${c.artist}'))) {
            result.add(c);
          }
        } on ProviderException catch (e) {
          if (e.code != 'identity_mismatch') rethrow;
        }
      }
    }

    await collect(rows);
    if (allowFallback && result.isEmpty) {
      final words = trimmed.split(RegExp(r'\s+'));
      // At most two additional searches. Only a verified title + track-level
      // performer match can be returned from these speculative prefixes.
      for (var removed = 1; removed <= 2 && removed < words.length; removed++) {
        final title = words.take(words.length - removed).join(' ');
        await collect(await rowsFor(title), titleQuery: title);
        if (result.isNotEmpty) break;
      }
    }
    return result;
  }

  bool _matches(SongCandidate requested, SongCandidate found) {
    if (normalized(requested.title) != normalized(found.title) ||
        normalized(requested.artist) != normalized(found.artist) ||
        !explicitEditionsCompatible(requested, found)) {
      return false;
    }
    if (requested.album != null &&
        (found.album == null ||
            normalized(requested.album!) != normalized(found.album!))) {
      return false;
    }
    if (requested.durationSeconds != null &&
        (found.durationSeconds == null ||
            (requested.durationSeconds! - found.durationSeconds!).abs() > 2)) {
      return false;
    }
    return true;
  }

  @override
  bool canReuseSearchForSelection(
    SongCandidate selection,
    List<SongCandidate> candidates,
  ) => false;
  @override
  Future<List<SongCandidate>> searchForSelection(
    SongCandidate selection, {
    required String fallbackQuery,
    CancellationToken? cancel,
  }) async => (await _search(
    selection.title,
    cancel: cancel,
    allowFallback: false,
  )).where((c) => _matches(selection, c)).toList();

  @override
  Future<SourceResult> resolve(
    SongCandidate candidate, {
    CancellationToken? cancel,
  }) async {
    SongCandidate actual;
    if (candidate.providerId == definition.id) {
      final id = _id(candidate.id);
      if (candidate.url != null &&
          candidate.url != 'https://$_host/v1/tracks/$id') {
        throw const ProviderException('invalid_selection');
      }
      actual = await _detail(id, cancel);
      if (!_matches(candidate, actual)) {
        throw const ProviderException('identity_mismatch');
      }
    } else {
      final matches = await searchForSelection(
        candidate,
        fallbackQuery: candidate.title,
        cancel: cancel,
      );
      if (matches.length != 1) {
        throw const ProviderException('identity_mismatch');
      }
      actual = matches.single;
    }
    return SourceResult(
      candidate: actual,
      body: '',
      metadata: actual.metadata,
      retrievedAt: DateTime.now().toUtc(),
      attribution: 'CDCat contributors — ${actual.url}',
      extra: {
        'metadataOnly': true,
        'sourceDocumentId': 'cdcat:track:${actual.id}',
        'rights': {
          'source': 'cdcat',
          'sourceId': actual.id,
          'sourceUrl': actual.url,
          'license': 'CC BY-SA 4.0',
          'licenseUrl': 'https://creativecommons.org/licenses/by-sa/4.0/',
          'attribution': 'CDCat contributors',
          'scope': 'catalog metadata; excludes lyrics and artwork',
        },
      },
    );
  }
}
