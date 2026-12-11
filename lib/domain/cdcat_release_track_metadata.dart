import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import '../providers/core/service.dart' show sameSong;
import 'edition_identity.dart';
import 'models.dart';
import 'song_identity.dart' show normalizeNameIdentity;

/// A saved CDCat release-track projection. Its digest detects corruption.
/// Anyone with access to a portable song file can produce a matching digest.
class CdcatReleaseTrackMetadata {
  CdcatReleaseTrackMetadata._(this._candidate, this.credits);

  static const extraKey = 'cdcatReleaseTrackMetadata';
  static const verification = 'unverified';
  static const attribution = 'CDCat contributors';
  static const license = 'CC BY-SA 4.0';
  static const licenseUrl = 'https://creativecommons.org/licenses/by-sa/4.0/';
  static const scope = 'catalog metadata; excludes lyrics and artwork';
  static const _maxProjectionBytes = 64 * 1024;
  static const _maxBase64Length = ((_maxProjectionBytes + 2) ~/ 3) * 4;
  static final _gzipTerminator = gzip.encode(const []);

  final SongCandidate _candidate;
  final List<({String role, String name})> credits;

  String get trackId => _candidate.id;
  String get url => _candidate.url!;
  String get title => _candidate.title;
  String get artist => _candidate.artist;
  String? get album => _candidate.album;
  double? get durationSeconds => _candidate.durationSeconds;

  /// Confines display to the current release-track selection. This is a
  /// consistency check and provides no recording identity or verification.
  bool matchesSelection(SongCandidate? selection) {
    if (selection == null ||
        selection.identity != _candidate.identity ||
        selection.recordingIds.isNotEmpty ||
        (selection.url != null && selection.url != url) ||
        !sameSong(selection, _candidate) ||
        !explicitEditionsCompatible(selection, _candidate)) {
      return false;
    }
    final selectedAlbum = selection.album;
    final selectedDuration = selection.durationSeconds;
    final candidateAlbum = album;
    final candidateDuration = durationSeconds;
    return (selectedAlbum == null ||
            (candidateAlbum != null &&
                normalizeNameIdentity(selectedAlbum) ==
                    normalizeNameIdentity(candidateAlbum))) &&
        (selectedDuration == null ||
            (selectedDuration.isFinite &&
                candidateDuration != null &&
                (selectedDuration - candidateDuration).abs() <= 2));
  }

  /// Returns a smaller portable envelope for a canonical version 1 projection.
  static Map<String, Object>? compressEnvelope(Object? envelope) {
    if (envelope is! Map ||
        envelope['version'] != 1 ||
        tryParse(envelope) == null) {
      return null;
    }
    final projection = envelope['projectionJson'] as String;
    final compressed = Uint8List.fromList(gzip.encode(utf8.encode(projection)));
    if (compressed.length > _maxProjectionBytes) return null;
    // zlib writes a platform-specific OS byte. Use the gzip "unknown" value.
    compressed[9] = 255;
    final result = <String, Object>{
      'version': 2,
      'verification': verification,
      'projectionGzipBase64': base64.encode(compressed),
      'projectionSha256': envelope['projectionSha256'] as String,
    };
    return utf8.encode(jsonEncode(result)).length <
            utf8.encode(jsonEncode(envelope)).length
        ? result
        : null;
  }

  /// Recovers a canonical version 1 envelope from a valid version 2 envelope.
  static Map<String, Object>? expandEnvelope(Object? envelope) {
    final expanded = _expandEnvelope(envelope);
    return expanded != null && tryParse(expanded) != null ? expanded : null;
  }

  static CdcatReleaseTrackMetadata? tryParse(Object? envelope) {
    if (envelope is Map && envelope['version'] == 2) {
      envelope = _expandEnvelope(envelope);
    }
    if (envelope is! Map ||
        envelope.length != 4 ||
        envelope['version'] is! int ||
        envelope['version'] != 1 ||
        envelope['verification'] != verification) {
      return null;
    }
    final projection = envelope['projectionJson'];
    final digest = envelope['projectionSha256'];
    if (projection is! String ||
        projection.length > _maxProjectionBytes ||
        digest is! String ||
        digest.length != 64 ||
        !_sha256.hasMatch(digest)) {
      return null;
    }
    final bytes = utf8.encode(projection);
    if (bytes.length > _maxProjectionBytes ||
        sha256.convert(bytes).toString() != digest) {
      return null;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(projection);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final candidate = decoded['candidate'];
    final metadata = decoded['metadata'];
    final retrievedAt = decoded['retrievedAt'];
    if (candidate is! Map ||
        metadata is! Map ||
        retrievedAt is! String ||
        retrievedAt.length > 32) {
      return null;
    }
    final date = DateTime.tryParse(retrievedAt);
    final id = candidate['id'];
    final title = candidate['title'];
    final artist = candidate['artist'];
    final album = candidate['album'];
    final duration = candidate['durationSeconds'];
    if (date == null ||
        id is! String ||
        !_trackId.hasMatch(id) ||
        !_safeText(title) ||
        !_safeText(artist) ||
        (album != null && !_safeText(album)) ||
        (duration != null &&
            (duration is! double ||
                !duration.isFinite ||
                duration <= 0 ||
                duration > 86400))) {
      return null;
    }
    final cdcat = metadata['cdcat'];
    if (cdcat is! Map) return null;
    final albumId = cdcat['albumId'];
    final rawCredits = cdcat['credits'];
    if ((albumId != null && (albumId is! int || albumId <= 0)) ||
        rawCredits is! List ||
        rawCredits.isEmpty ||
        rawCredits.length > 100) {
      return null;
    }
    final credits = <({String role, String name})>[];
    var creditCharacters = 0;
    for (final credit in rawCredits) {
      if (credit is! Map) return null;
      final role = credit['role'];
      final name = credit['name'];
      if (role is! String || !_roles.contains(role) || !_safeText(name, 200)) {
        return null;
      }
      creditCharacters += (name as String).length;
      if (creditCharacters > 8192) return null;
      credits.add((role: role, name: name));
    }

    // Rebuild the exact service projection. Byte equality also rejects
    // duplicate keys, extra fields, and noncanonical values anywhere in it.
    final url = 'https://api.cdcat.net/v1/tracks/$id';
    final canonical = jsonEncode({
      'version': 1,
      'providerId': 'cdcat',
      'sourceId': 'cdcat:$id',
      'candidate': {
        'id': id,
        'title': title,
        'artist': artist,
        'album': ?album,
        'durationSeconds': ?duration,
        'url': url,
      },
      'metadata': {
        'identityScope': 'releaseTrack',
        'metadataOnly': true,
        'cdcat': {
          'trackId': id,
          'credits': [
            for (final credit in credits)
              {'role': credit.role, 'name': credit.name},
          ],
          'albumId': ?albumId,
        },
      },
      'rights': {
        'source': 'cdcat',
        'sourceId': id,
        'sourceUrl': url,
        'license': license,
        'licenseUrl': licenseUrl,
        'attribution': attribution,
        'scope': scope,
      },
      'attribution': '$attribution — $url',
      'retrievedAt': date.toUtc().toIso8601String(),
      'matchKind': 'sameSong',
      'matchReason': 'same_song',
    });
    if (canonical != projection) return null;

    return CdcatReleaseTrackMetadata._(
      SongCandidate(
        providerId: 'cdcat',
        id: id,
        title: title as String,
        artist: artist as String,
        album: album as String?,
        durationSeconds: duration as double?,
        url: url,
      ),
      List.unmodifiable(credits),
    );
  }

  static Map<String, Object>? _expandEnvelope(Object? envelope) {
    if (envelope is! Map ||
        envelope.length != 4 ||
        envelope['version'] is! int ||
        envelope['version'] != 2 ||
        envelope['verification'] != verification) {
      return null;
    }
    final digest = envelope['projectionSha256'];
    if (digest is! String || digest.length != 64 || !_sha256.hasMatch(digest)) {
      return null;
    }
    final bytes = _decodeCompressedProjection(envelope['projectionGzipBase64']);
    if (bytes == null) return null;
    try {
      final projection = utf8.decode(bytes);
      // The UTF-8 codec strips a leading BOM, which the canonical bytes lack.
      if (utf8.encode(projection).length != bytes.length) return null;
      return {
        'version': 1,
        'verification': verification,
        'projectionJson': projection,
        'projectionSha256': digest,
      };
    } on FormatException {
      return null;
    }
  }

  static Uint8List? _decodeCompressedProjection(Object? encoded) {
    if (encoded is! String || encoded.length > _maxBase64Length) return null;
    try {
      final compressed = base64.decode(encoded);
      if (compressed.length < 20 ||
          compressed.length > _maxProjectionBytes ||
          compressed[0] != 0x1f ||
          compressed[1] != 0x8b ||
          base64.encode(compressed) != encoded) {
        return null;
      }
      final size = ByteData.sublistView(
        compressed,
      ).getUint32(compressed.length - 4, Endian.little);
      if (size > _maxProjectionBytes) return null;
      final output = _BoundedProjectionSink(size);
      final decoder = gzip.decoder.startChunkedConversion(output);
      decoder.add(compressed);
      // Dart's inflater can accept a truncated final member. A complete empty
      // member forces any partial trailer or trailing garbage through zlib.
      decoder.add(_gzipTerminator);
      decoder.close();
      return output.takeBytes();
    } on FormatException {
      return null;
    }
  }
}

class _BoundedProjectionSink implements Sink<List<int>> {
  _BoundedProjectionSink(this._length);

  final int _length;
  final _bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (_bytes.length + data.length > _length) {
      throw const FormatException('CDCat projection exceeds declared size');
    }
    _bytes.add(data);
  }

  @override
  void close() {
    if (_bytes.length != _length) {
      throw const FormatException('CDCat projection size does not match');
    }
  }

  Uint8List takeBytes() => _bytes.takeBytes();
}

final _sha256 = RegExp(r'^[a-f0-9]{64}$');
final _trackId = RegExp(r'^[1-9][0-9]{0,9}$');
final _unsafeCharacters = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u200e\u200f\u2028\u2029\u202a-\u202e\u2066-\u2069<>]',
);
final _link = RegExp(r'https?://', caseSensitive: false);
const _roles = {'artist', 'vocals', 'composer', 'lyricist', 'arranger'};

bool _safeText(Object? value, [int limit = 500]) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= limit &&
    value.trim() == value &&
    !_unsafeCharacters.hasMatch(value) &&
    !_link.hasMatch(value);
