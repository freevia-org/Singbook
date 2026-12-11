import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import '../domain/chordpro.dart';
import '../domain/models.dart';

const _revision = 'ef8a5447a7610e9d4d7efcc4fb390032a29db8f7';
const _prefix = ['ShakaLei', 'open-source-orchestrator', _revision, 'catalog'];
final _segment = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

/// Opt-in external package. It does not alter canonical ChordPro serialization.
/// The chart can still contain full source evidence and is not privacy-filtered.
/// Contributor markers are recorded data, not independently authenticated.
Uint8List composeOrchestratorCreditsZip(SongDocument song) {
  final explicit = <String>{};
  void addId(Object? value) {
    if (value is! String || value.isEmpty || value.length > 2000) {
      throw const FormatException('invalid_contributor_markers');
    }
    explicit.add(value);
  }

  void addList(Object? value) {
    if (value is! List || value.length > 10000) {
      throw const FormatException('invalid_contributor_markers');
    }
    for (final item in value) {
      addId(item);
    }
  }

  if (song.extra.containsKey('selectedSourceId')) {
    addId(song.extra['selectedSourceId']);
  }
  for (final key in [
    'chordSourceIds',
    'sectionSourceIds',
    'corroboratedKeySourceIds',
  ]) {
    if (song.extra.containsKey(key)) addList(song.extra[key]);
  }
  for (final key in ['fieldOrigins', 'fieldContributors']) {
    if (!song.extra.containsKey(key)) continue;
    final value = song.extra[key];
    if (value is! Map || value.length > 1000) {
      throw const FormatException('invalid_contributor_markers');
    }
    for (final marker in value.values) {
      if (key == 'fieldOrigins') {
        addId(marker);
      } else {
        addList(marker);
      }
    }
  }
  for (final track in song.timingTracks) {
    if (track.status != TimingStatus.usable || track.cues.isEmpty) continue;
    final binding = track.extra['binding'];
    if (binding is Map && binding.containsKey('sourceId')) {
      addId(binding['sourceId']);
    }
  }
  final requested = explicit
      .where((id) => id.startsWith('orchestrator:'))
      .toSet();
  if (requested.isEmpty || requested.length > 50) {
    throw const FormatException('unverified_contributor');
  }
  final sources = <SourceResult>[];
  for (final id in requested) {
    final matches = song.sources.where((s) => s.id == id).toList();
    if (matches.length != 1 ||
        matches.single.candidate.providerId != 'orchestrator') {
      throw const FormatException('unverified_contributor');
    }
    sources.add(matches.single);
  }
  final lines = <String>[];
  final seen = <String>{};
  for (final source in sources) {
    final candidate = source.candidate;
    final url = _publicSourceUrl(candidate);
    final rights = jsonMap(source.extra['rights']);
    final artist = _safeName(candidate.artist);
    if (url == null ||
        artist == null ||
        source.matchKind == MatchKind.rejected ||
        source.hasPendingMatchCheck ||
        source.extra['sourceDocumentId'] != candidate.identity ||
        source.extra['revision'] != _revision ||
        candidate.metadata['repositoryRevision'] != _revision ||
        rights['source'] != 'orchestrator' ||
        rights['sourceId'] != candidate.id ||
        rights['sourceUrl'] != url ||
        rights['license'] != 'CC BY-SA 4.0 (project statement)') {
      throw const FormatException('unverified_contributor');
    }
    if (!seen.add(candidate.identity)) {
      throw const FormatException('unverified_contributor');
    }
    final comparison = source.body.trim().isEmpty
        ? 'Stored source body unavailable; body changes cannot be assessed.'
        : song.body == source.body
        ? 'Exported chart body exactly matches the stored source body.'
        : 'Exported chart body differs from the stored source body.';
    lines.add('Catalog artist: $artist\nSource: $url\n$comparison');
  }
  final chart = utf8.encode(ChordProCodec().encode(song));
  final hash = sha256.convert(chart);
  final credits = utf8.encode(
    [
      'Credits for chart.cho',
      'SHA-256: $hash',
      '',
      'Open Source Orchestrator — Shaka Lei Kaumaka & the AI ʻohana',
      ...lines,
      'Project license statement: CC BY-SA 4.0',
      'License: https://creativecommons.org/licenses/by-sa/4.0/',
      'Per-work rights are unverified; maker and third-party rights may differ.',
      'Metadata may differ even when chart bodies match.',
      'Chart and chord placement are unverified; review draft status.',
      'Other sources, if any, are not covered by this notice.',
      '',
    ].join('\n'),
  );
  final archive = Archive()
    ..add(ArchiveFile.bytes('chart.cho', chart))
    ..add(ArchiveFile.bytes('CREDITS.txt', credits));
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

String? _safeName(String value) {
  final name = value.trim();
  if (name.isEmpty ||
      name.length > 200 ||
      RegExp(
        r'[\x00-\x1f\x7f-\x9f\u200e\u200f\u2028\u2029\u202a-\u202e\u2066-\u2069{}]',
      ).hasMatch(name)) {
    return null;
  }
  return name;
}

String? _publicSourceUrl(SongCandidate candidate) {
  final value = candidate.url;
  if (value == null || value.length > 1400) return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'raw.githubusercontent.com' ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  final parts = uri.pathSegments;
  if (parts.length < _prefix.length + 2 || parts.length > _prefix.length + 9) {
    return null;
  }
  for (var i = 0; i < _prefix.length; i++) {
    if (parts[i] != _prefix[i]) return null;
  }
  final path = parts.skip(_prefix.length).toList();
  if (path.any((s) => !_segment.hasMatch(s) || s == '.' || s == '..') ||
      !path.last.toLowerCase().endsWith('.pro') ||
      path.join('/') != candidate.id) {
    return null;
  }
  final canonical = Uri(
    scheme: 'https',
    host: 'raw.githubusercontent.com',
    pathSegments: parts,
  ).toString();
  return canonical == value ? canonical : null;
}
