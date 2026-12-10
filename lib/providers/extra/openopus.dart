import 'dart:convert';

import '../provider.dart';
import 'common.dart' show PacedQueue, strictObject, sourceEvidence;

/// Experimental composition catalog. Composer credit is not a performer or a
/// recording; this adapter is not registered or enabled in the application.
class OpenOpusProvider implements LyricsProvider, ContextualLyricsSearch {
  OpenOpusProvider(
    this.transport, {
    Duration interval = const Duration(seconds: 1),
  }) : _queue = PacedQueue(interval);
  final ProviderTransport transport;
  final PacedQueue _queue;
  static const _host = 'api.openopus.org';
  static const _maxBytes = 512 * 1024;
  @override
  final definition = const ProviderDefinition(
    id: 'openopus',
    name: 'Open Opus',
    accessMode: 'publicApi',
    capabilities: {'catalog', 'metadata'},
    enabledByDefault: false,
    website: 'https://openopus.org/',
  );
  String _id(Object? value) {
    if (value is! String || !RegExp(r'^[1-9][0-9]{0,11}$').hasMatch(value)) {
      throw const ProviderException('invalid_selection');
    }
    return value;
  }

  String _text(Object? value, {bool empty = false}) {
    if (value is! String ||
        value.length > 500 ||
        (!empty && value.trim().isEmpty) ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      throw const ProviderException('invalid_response');
    }
    return value.trim();
  }

  Uri _detailUri(String id) => Uri.https(_host, '/work/detail/${_id(id)}.json');
  Future<Map<String, dynamic>> _get(Uri uri, CancellationToken? cancel) async {
    final text = await _queue.run(
      () => transport.getTextNoRedirects(
        uri,
        allowedHosts: {_host},
        maxBytes: _maxBytes,
        cancel: cancel,
      ),
      cancel,
    );
    try {
      final data = strictObject(jsonDecode(text));
      if (strictObject(data['status'])['success'] != 'true') {
        throw const ProviderException('unavailable');
      }
      return data;
    } on FormatException {
      throw const ProviderException('invalid_response');
    }
  }

  SongCandidate _candidate(Object? composerValue, Object? workValue) {
    final composer = strictObject(composerValue);
    final work = strictObject(workValue);
    final workId = _id(work['id']);
    final composerId = _id(composer['id']);
    final composerName = _text(composer['complete_name']);
    final title = _text(work['title']);
    final subtitle = work['subtitle'] == null
        ? ''
        : _text(work['subtitle'], empty: true);
    final genre = work['genre'] == null
        ? ''
        : _text(work['genre'], empty: true);
    return SongCandidate(
      providerId: definition.id,
      id: workId,
      title: title,
      artist: '',
      url: _detailUri(workId).toString(),
      metadata: {
        'identityScope': 'composition',
        'composer': composerName,
        'credits': [
          {'role': 'composer', 'name': composerName},
        ],
        'openOpusComposerId': composerId,
        'openOpusWorkId': workId,
        if (subtitle.isNotEmpty) 'subtitle': subtitle,
        if (genre.isNotEmpty) 'genre': genre,
      },
    );
  }

  @override
  Future<List<SongCandidate>> search(
    String query, {
    CancellationToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final text = query.trim();
    if (text.isEmpty ||
        text.length > 120 ||
        utf8.encode(text).length > 240 ||
        text == '.' ||
        text == '..' ||
        text.contains(RegExp(r'[/\\%]')) ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(text)) {
      return [];
    }
    final uri = Uri(
      scheme: 'https',
      host: _host,
      pathSegments: ['omnisearch', text, '0.json'],
    );
    final data = await _get(uri, cancel);
    final rows = data['results'];
    if (rows is! List || rows.length > 100) {
      throw const ProviderException('invalid_response');
    }
    final candidates = <SongCandidate>[];
    final ids = <String>{};
    var incompleteComposers = 0;
    for (final row in rows) {
      final item = strictObject(row);
      if (item['work'] == null) continue;
      final composer = strictObject(item['composer']);
      final work = strictObject(item['work']);
      // Missing composer names occur in otherwise valid publisher rows. Do
      // not infer one from a short name or discard unrelated valid works.
      // Validate mandatory IDs and work title even when skipping the row.
      _id(composer['id']);
      _id(work['id']);
      _text(work['title']);
      final name = composer['complete_name'];
      if (name == null || name is String && name.trim().isEmpty) {
        incompleteComposers++;
        continue;
      }
      final candidate = _candidate(composer, work);
      if (!ids.add(candidate.id)) {
        throw const ProviderException('identity_mismatch');
      }
      candidates.add(candidate);
    }
    if (candidates.isEmpty && incompleteComposers > 0) {
      throw const ProviderException(
        'extraction_failed',
        'composer_identity_missing',
      );
    }
    cancel?.throwIfCancelled();
    return candidates;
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
  }) async {
    cancel?.throwIfCancelled();
    return [];
  }

  @override
  Future<SourceResult> resolve(
    SongCandidate candidate, {
    CancellationToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    if (candidate.providerId != definition.id ||
        candidate.artist.isNotEmpty ||
        candidate.recordingIds.isNotEmpty ||
        candidate.album != null ||
        candidate.durationSeconds != null) {
      throw const ProviderException('invalid_selection');
    }
    final id = _id(candidate.id);
    final uri = _detailUri(id);
    if (candidate.url != null && candidate.url != uri.toString()) {
      throw const ProviderException('invalid_selection');
    }
    final expectedComposerId = _id(candidate.metadata['openOpusComposerId']);
    final expectedComposer = _text(candidate.metadata['composer']);
    final expectedTitle = _text(candidate.title);
    final data = await _get(uri, cancel);
    final actual = _candidate(data['composer'], data['work']);
    if (actual.id != id ||
        actual.title != expectedTitle ||
        actual.metadata['openOpusComposerId'] != expectedComposerId ||
        actual.metadata['composer'] != expectedComposer ||
        (candidate.metadata['subtitle'] ?? '') !=
            (actual.metadata['subtitle'] ?? '')) {
      throw const ProviderException('identity_mismatch');
    }
    cancel?.throwIfCancelled();
    const attribution =
        'Open Opus contributors — composition metadata, CC0 1.0; composer is not a performer';
    return SourceResult(
      candidate: actual,
      body: '',
      metadata: actual.metadata,
      matchKind: MatchKind.unverified,
      attribution: attribution,
      retrievedAt: DateTime.now().toUtc(),
      extra: sourceEvidence(
        actual,
        license: 'CC0 1.0',
        licenseUrl: 'https://creativecommons.org/publicdomain/zero/1.0/',
        attribution: attribution,
        permissions: {'status': 'publisher_statement'},
        provenanceNote:
            'Composition metadata only; no performer, recording, lyrics, portrait or artwork inferred.',
      ),
    );
  }
}
