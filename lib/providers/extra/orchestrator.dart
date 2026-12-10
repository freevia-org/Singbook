import 'dart:convert';

import '../../domain/chordpro.dart';
import '../../domain/edition_identity.dart' show explicitEditionsCompatible;
import '../provider.dart';
import 'common.dart'
    show queryMatches, strictObject, remoteChordPro, sourceEvidence;

String _identity(String text) =>
    text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Experimental pinned repository adapter. Not registered or enabled.
class OrchestratorProvider implements LyricsProvider {
  OrchestratorProvider(this.transport);
  final ProviderTransport transport;
  static const _host = 'raw.githubusercontent.com';
  static const _repository =
      'https://github.com/ShakaLei/open-source-orchestrator';
  static const _ref = 'ef8a5447a7610e9d4d7efcc4fb390032a29db8f7';
  static const _root = [
    'ShakaLei',
    'open-source-orchestrator',
    _ref,
    'catalog',
  ];
  static const _maxIndex = 2 * 1024 * 1024;
  static const _maxSong = 256 * 1024;
  @override
  final definition = const ProviderDefinition(
    id: 'orchestrator',
    name: 'Open Source Orchestrator',
    capabilities: {'catalog', 'lyrics', 'chords'},
    accessMode: 'publicRepository',
    enabledByDefault: false,
    website: _repository,
  );

  String _text(Object? value) {
    if (value is! String ||
        value.trim().isEmpty ||
        value.length > 500 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
      throw const ProviderException('invalid_response');
    }
    return value.trim();
  }

  List<String> _path(Object? directory, Object? file) {
    if (directory is! String ||
        file is! String ||
        directory.length > 500 ||
        file.length > 200) {
      throw const ProviderException('invalid_response');
    }
    final dirs = directory.split('/');
    final validSegment = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');
    if (dirs.isEmpty ||
        dirs.length > 8 ||
        dirs.any(
          (part) => !validSegment.hasMatch(part) || part == '.' || part == '..',
        ) ||
        !validSegment.hasMatch(file) ||
        !file.toLowerCase().endsWith('.pro') ||
        file == '.' ||
        file == '..') {
      throw const ProviderException('invalid_response');
    }
    return [...dirs, file];
  }

  Uri _uri(List<String> segments) =>
      Uri(scheme: 'https', host: _host, pathSegments: [..._root, ...segments]);

  Future<String> _get(Uri uri, int maxBytes, CancellationToken? cancel) async =>
      transport.getText(
        uri,
        allowedHosts: {_host},
        maxBytes: maxBytes,
        cancel: cancel,
      );

  Future<List<SongCandidate>> _catalog(CancellationToken? cancel) async {
    final text = await _get(_uri(['index.json']), _maxIndex, cancel);
    Object? parsed;
    try {
      parsed = jsonDecode(text);
    } on FormatException {
      throw const ProviderException('invalid_response');
    }
    final artists = strictObject(parsed)['artists'];
    if (artists is! List || artists.length > 5000) {
      throw const ProviderException('invalid_response');
    }
    final candidates = <SongCandidate>[];
    final ids = <String>{};
    for (final entry in artists) {
      final artist = strictObject(entry);
      final name = _text(artist['name']);
      final note = artist['note'];
      if (note != null &&
          (note is! String ||
              note.length > 2000 ||
              RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(note))) {
        throw const ProviderException('invalid_response');
      }
      final songs = artist['songs'];
      if (songs is! List || songs.length > 5000) {
        throw const ProviderException('invalid_response');
      }
      for (final entry in songs) {
        final song = strictObject(entry);
        final path = _path(artist['dir'], song['file']);
        final id = path.join('/');
        if (!ids.add(id) || ids.length > 20000) {
          throw const ProviderException('invalid_response');
        }
        final status = song['status'] == null ? null : _text(song['status']);
        final artistStatus = artist['status'] == null
            ? null
            : _text(artist['status']);
        final metadata = <String, dynamic>{
          'identityScope': 'catalogSong',
          'repositoryRevision': _ref,
        };
        if (status != null) metadata['songStatus'] = status;
        if (artistStatus != null) metadata['artistStatus'] = artistStatus;
        if (note is String && note.trim().isNotEmpty) {
          metadata['artistNote'] = note;
        }
        candidates.add(
          SongCandidate(
            providerId: definition.id,
            id: id,
            title: _text(song['title']),
            artist: name,
            url: _uri(path).toString(),
            metadata: metadata,
          ),
        );
      }
    }
    return candidates;
  }

  @override
  Future<List<SongCandidate>> search(
    String query, {
    CancellationToken? cancel,
  }) async {
    if (query.trim().isEmpty || query.length > 500) return [];
    final catalog = await _catalog(cancel);
    return catalog
        .where((c) => queryMatches(query, '${c.title} ${c.artist}'))
        .take(50)
        .toList();
  }

  @override
  Future<SourceResult> resolve(
    SongCandidate candidate, {
    CancellationToken? cancel,
  }) async {
    final catalog = await _catalog(cancel);
    final matches = catalog
        .where(
          (c) =>
              _identity(c.title) == _identity(candidate.title) &&
              _identity(c.artist) == _identity(candidate.artist) &&
              (candidate.providerId != definition.id || c.id == candidate.id),
        )
        .toList();
    if (matches.length != 1) throw const ProviderException('identity_mismatch');
    final actual = matches.single;
    if (!explicitEditionsCompatible(candidate, actual)) {
      throw const ProviderException('identity_mismatch');
    }
    if (candidate.providerId != definition.id &&
        (candidate.album != null ||
            candidate.durationSeconds != null ||
            ['version', 'edition', 'disambiguation', 'recording'].any(
              (key) => [
                candidate.metadata[key],
                candidate.extra[key],
              ].any((v) => v is String && v.trim().isNotEmpty),
            ))) {
      // The index offers no independent evidence for these fields.
      throw const ProviderException('identity_mismatch');
    }
    if (candidate.providerId == definition.id &&
        candidate.url != null &&
        candidate.url != actual.url) {
      throw const ProviderException('invalid_selection');
    }
    final rawBytes = await transport.getBytes(
      Uri.parse(actual.url!),
      allowedHosts: {_host},
      maxBytes: _maxSong,
      cancel: cancel,
    );
    final String raw;
    try {
      raw = utf8.decode(rawBytes);
    } on FormatException {
      throw const ProviderException('invalid_response');
    }
    final header = <String, List<String>>{};
    final directive = RegExp(
      r'^\s*\{(title|t|artist)\s*:\s*(.*?)\}\s*$',
      caseSensitive: false,
    );
    final safe = remoteChordPro(
      raw.startsWith('\uFEFF') ? raw.substring(1) : raw,
    );
    final headerText = safe;
    var inHeader = true;
    var sawHeader = false;
    for (final line in headerText.replaceAll('\r\n', '\n').split('\n')) {
      if (line.trim().isEmpty) {
        if (sawHeader) inHeader = false;
      } else if (RegExp(r'^\s*\{.*\}\s*$').hasMatch(line) ||
          line.trimLeft().startsWith('#')) {
        sawHeader = true;
      } else {
        inHeader = false;
      }
      if (!inHeader) break;
      final m = directive.firstMatch(line);
      if (m != null) {
        final key = m[1]!.toLowerCase() == 't' ? 'title' : m[1]!.toLowerCase();
        header.putIfAbsent(key, () => []).add(m[2]!.trim());
      }
    }
    if (header['title']?.length != 1 ||
        header['artist']?.length != 1 ||
        _identity(header['title']!.single) != _identity(actual.title) ||
        _identity(header['artist']!.single) != _identity(actual.artist)) {
      throw const ProviderException('identity_mismatch');
    }
    final doc = ChordProCodec().decode(safe);
    if (_identity(doc.title) != _identity(actual.title) ||
        _identity(doc.artist) != _identity(actual.artist)) {
      throw const ProviderException('identity_mismatch');
    }
    if (!doc.hasChords) throw const ProviderException('extraction_failed');
    final attribution =
        'Open Source Orchestrator — Shaka Lei Kaumaka & the AI ʻohana — ${actual.artist}; unverified chart, review draft status and chord placement; project states CC BY-SA 4.0, per-work rights unverified; ${actual.url}';
    final cleanMetadata = <String, dynamic>{};
    for (final key in ['key', 'capo', 'tempo', 'timeSignature', 'tuning']) {
      final value = doc.metadata[key];
      if (value is String && value.length <= 500 ||
          value is num && value.isFinite) {
        cleanMetadata[key] = value;
      }
    }
    return SourceResult(
      candidate: actual,
      body: doc.body,
      metadata: cleanMetadata,
      matchKind: MatchKind.unverified,
      attribution: attribution,
      retrievedAt: DateTime.now().toUtc(),
      extra: {
        ...sourceEvidence(
          actual,
          license: 'CC BY-SA 4.0 (project statement)',
          licenseUrl: 'https://creativecommons.org/licenses/by-sa/4.0/',
          attribution: attribution,
          revision: _ref,
          permissions: {'status': 'unverified'},
          provenanceNote:
              'Project license statement only; maker and third-party rights may differ; per-work authorization unverified.',
        ),
        'originalPayload': {
          'contentType': 'text/chordpro',
          'encoding': 'utf-8',
          'base64': base64Encode(rawBytes),
          'httpBodyBytesExact': true,
        },
        'orchestrator': {
          ...actual.metadata,
          'warning':
              'Unverified chart; review draft status, chord placement and rights.',
        },
      },
    );
  }
}
