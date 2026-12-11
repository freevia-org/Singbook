import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../domain/arrangement.dart' show chordPattern;
import '../domain/models.dart';

/// Per-item evidence supplied by the caller, who establishes the pin externally,
/// checks the original TXT digest, and reviews the item's rights. The importer
/// checks the converted JSON digest against the supplied pin. A matching digest
/// alone establishes neither publisher authenticity nor rights.
class SonglineProvenance {
  const SonglineProvenance({
    required this.commit,
    required this.filename,
    required this.sourceSha256,
    required this.convertedSha256,
    required this.expectedTitle,
    required this.expectedArtist,
    required this.attribution,
    required this.rightsStatement,
    required this.rightsBasis,
    required this.notices,
  });

  final String commit, filename, sourceSha256, convertedSha256;
  final String expectedTitle, expectedArtist, attribution;
  final String rightsStatement, rightsBasis;
  final List<String> notices;

  String get url =>
      'https://github.com/mbhewitt/songline/blob/$commit/songs/$filename';

  JsonMap _evidence() {
    _require(_matches(RegExp(r'[0-9a-f]{40}'), commit), 'source commit');
    _require(
      _matches(RegExp(r'[a-z0-9_][a-z0-9_-]{0,80}\.txt'), filename),
      'source filename',
    );
    final sha = RegExp(r'[0-9a-f]{64}');
    _require(_matches(sha, sourceSha256), 'source hash');
    _require(_matches(sha, convertedSha256), 'converted hash');
    _require(notices.isNotEmpty && notices.length <= 8, 'source notices');
    return {
      'evidenceOrigin': 'callerSupplied',
      'url': url,
      'commit': commit,
      'filename': filename,
      'sourceSha256': sourceSha256,
      'convertedSha256': convertedSha256,
      'attribution': _string(attribution, 'attribution', 500),
      'rightsStatement': _string(rightsStatement, 'rights statement', 500),
      'rightsBasis': _string(rightsBasis, 'rights basis', 1000),
      'notices': [
        for (final notice in notices) _string(notice, 'notice', 4000),
      ],
    };
  }
}

const _format = 'sing-app/1';
const _extraKey = 'songlineScoreImport';
const _maxConvertedBytes = 4 * 1024 * 1024;
const _maxBeats = 100000;
// The reference converter rounds note onsets to four decimal places.
const _onsetTolerance = 0.000051;
const _beatTolerance = 0.000001;
// Unicode-mode matching treats a valid surrogate pair as one scalar value.
final _unpairedSurrogate = RegExp(r'[\uD800-\uDFFF]', unicode: true);
final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');
final _lyricSpacing = RegExp(r'\s', unicode: true);
final _chordProSyntax = RegExp(r'[\\\[\]{}#]');

/// Imports pinned JSON emitted by Songline's reference TXT converter.
/// This subset requires its evenly spaced per-bar chords and full-meter bars.
/// The unrolled score is kept in x_verse; ChordPro has lyric-relative anchors.
/// The source is a score, so it supplies no recording identity or timing track.
SongDocument importSonglineScore(
  Uint8List convertedBytes, {
  required String documentId,
  required SonglineProvenance provenance,
}) {
  final evidence = provenance._evidence();
  _require(
    convertedBytes.isNotEmpty && convertedBytes.length <= _maxConvertedBytes,
    'converted file size',
  );
  final snapshot = Uint8List.fromList(convertedBytes);
  _require(
    sha256.convert(snapshot).toString() == provenance.convertedSha256,
    'converted file hash',
  );
  final input = _map(jsonDecode(utf8.decode(snapshot)), 'score');
  _string(documentId, 'document ID', 200);
  _require(input['format'] == _format, 'format');
  final title = _string(input['title'], 'title', 240);
  final artist = _string(input['artist'], 'artist', 240, allowEmpty: true);
  final unsafeHeader = RegExp(r'[{}\u2028\u2029]');
  _require(
    !unsafeHeader.hasMatch(title) && !unsafeHeader.hasMatch(artist),
    'title or artist',
  );
  final key = _string(input['key'], 'key', 12, allowEmpty: true);
  _require(_matches(RegExp(r'(?:[A-G][#b]?m?)?'), key), 'key');
  _require(
    title == provenance.expectedTitle && artist == provenance.expectedArtist,
    'pinned work identity',
  );
  final tempo = _number(input['tempo'], 'tempo', 1, 1000);
  final total = _number(input['totalBeats'], 'total beats', 0, _maxBeats);
  final bars = <JsonMap>[];
  final chordEvents = <({num beat, String name, int pass})>[];
  final barByOccurrence = <(int, int), JsonMap>{};
  num nextBar = 0;
  for (final item in _list(input['bars'], 'bars', 2048)) {
    final bar = _map(item, 'bar');
    final n = _integer(bar['n'], 'bar number', 1, 2048);
    final pass = _integer(bar['pass'], 'bar pass', 1, 2048);
    final onset = _number(bar['t'], 'bar start', 0, total);
    final length = _number(bar['beats'], 'bar length', 0, 128);
    final ts = _list(bar['ts'], 'time signature', 2);
    _require(ts.length == 2, 'time signature');
    final top = _integer(ts[0], 'meter numerator', 1, 32);
    final bottom = _integer(ts[1], 'meter denominator', 1, 64);
    _require(
      _near(onset, nextBar) &&
          _near(length, top * 4 / bottom) &&
          !barByOccurrence.containsKey((n, pass)),
      'bar chronology, length or occurrence',
    );
    nextBar = onset + length;
    final chords = <JsonMap>[];
    final entries = _list(bar['chords'], 'bar chords', 32, allowEmpty: true);
    for (final (index, item) in entries.indexed) {
      final chord = _map(item, 'chord');
      final beat = _number(chord['t'], 'chord start', onset, nextBar);
      _require(
        _near(beat, onset + length * index / entries.length) &&
            beat < nextBar &&
            (chordEvents.isEmpty || beat > chordEvents.last.beat),
        'TXT-derived chord chronology or spacing',
      );
      final name = _string(chord['name'], 'chord name', 32);
      _require(_matches(chordPattern, '[$name]'), 'unsupported chord symbol');
      final event = <String, dynamic>{'t': beat, 'name': name};
      chords.add(event);
      chordEvents.add((beat: beat, name: name, pass: pass));
    }
    final validated = <String, dynamic>{
      'n': n,
      'pass': pass,
      't': onset,
      'beats': length,
      'ts': [top, bottom],
      'chords': chords,
    };
    bars.add(validated);
    barByOccurrence[(n, pass)] = validated;
  }
  _require(_near(nextBar, total), 'total beats and bar duration');

  final notes = <JsonMap>[];
  num previousEnd = 0;
  num previousOnset = -1;
  for (final item in _list(input['notes'], 'notes', 24000)) {
    final note = _map(item, 'note');
    final beat = _number(note['t'], 'note start', 0, total);
    final duration = _number(note['dur'], 'note duration', 0, total);
    final midi = _integer(note['midi'], 'MIDI pitch', 0, 127);
    final bar = _integer(note['bar'], 'note bar', 1, 2048);
    final pass = _integer(note['pass'], 'note pass', 1, 2048);
    final lyric = _string(note['lyric'], 'syllable', 80, allowEmpty: true);
    final hyphen = note['hyphen'];
    final melisma = note['melisma'];
    _require(
      hyphen is bool &&
          melisma is bool &&
          !(lyric.isEmpty && hyphen) &&
          !(lyric.isNotEmpty && melisma) &&
          !lyric.contains(_lyricSpacing) &&
          !lyric.contains(_chordProSyntax),
      'syllable or lyric flags',
    );
    final occurrence = barByOccurrence[(bar, pass)];
    _require(occurrence != null, 'note bar occurrence');
    final start = occurrence!['t'] as num;
    final end = start + (occurrence['beats'] as num);
    _require(
      duration > 0 &&
          beat > previousOnset &&
          beat >= previousEnd - _onsetTolerance &&
          beat >= start - _onsetTolerance &&
          beat < end &&
          beat + duration <= total + _onsetTolerance,
      'note chronology or duration',
    );
    previousOnset = beat;
    previousEnd = beat + duration;
    notes.add({
      't': beat,
      'dur': duration,
      'midi': midi,
      'lyric': lyric,
      'hyphen': hyphen,
      'melisma': melisma,
      'bar': bar,
      'pass': pass,
    });
  }
  final (body, betweenOnsets) = _projectChordPro(notes, chordEvents);
  final firstMeter = (bars.first['ts'] as List<int>).join('/');
  return SongDocument(
    id: documentId,
    title: title,
    artist: artist,
    body: body,
    metadata: {
      if (key.isNotEmpty) 'key': key,
      'tempo': tempo,
      'timeSignature': firstMeter,
    },
    sources: [
      SourceResult(
        candidate: SongCandidate(
          providerId: 'songline-local-score',
          id: '${provenance.commit}/${provenance.filename}',
          title: title,
          artist: artist,
          url: provenance.url,
        ),
        body: body,
        attribution: provenance.attribution,
        extra: {_extraKey: evidence},
      ),
    ],
    extra: {
      _extraKey: {
        'format': _format,
        'beatUnit': 'quarterNote',
        'tempo': tempo,
        'totalBeats': total,
        'bars': bars,
        'notes': notes,
        'betweenSyllableOnsetChordCount': betweenOnsets,
      },
    },
  );
}

(String, int) _projectChordPro(
  List<JsonMap> notes,
  List<({num beat, String name, int pass})> chords,
) {
  final lines = <String>[];
  var line = StringBuffer();
  int? currentPass;
  var chordIndex = 0;
  var betweenOnsets = 0;
  var haveSyllable = false;
  var haveSyllableInLine = false;
  var joining = false;
  var newPhrase = false;

  void flush() {
    if (line.isNotEmpty) lines.add(line.toString());
    line = StringBuffer();
    haveSyllableInLine = false;
  }

  void enterPass(int pass) {
    if (currentPass != null && currentPass != pass) {
      _require(!joining, 'word crosses playback passes');
      flush();
      lines.add('');
    }
    currentPass = pass;
  }

  void appendChord() {
    final chord = chords[chordIndex++];
    enterPass(chord.pass);
    line.write('[${chord.name}]');
  }

  for (final note in notes) {
    final text = note['lyric'] as String;
    if (text.isEmpty) {
      _require(note['melisma'] != true || haveSyllable, 'orphan melisma');
      continue;
    }
    final beat = note['t'] as num;
    final pass = note['pass'] as int;
    while (chordIndex < chords.length &&
        chords[chordIndex].beat < beat - _onsetTolerance) {
      appendChord();
      betweenOnsets++;
    }
    enterPass(pass);
    if (newPhrase || !haveSyllableInLine) {
      flush();
    } else if (!joining) {
      line.write(' ');
    }
    if (chordIndex < chords.length &&
        _near(chords[chordIndex].beat, beat, _onsetTolerance)) {
      _require(chords[chordIndex].pass == pass, 'chord at pass boundary');
      appendChord();
    }
    line.write(text);
    joining = note['hyphen'] as bool;
    newPhrase = !joining && RegExp(r'[.!?]$').hasMatch(text);
    haveSyllable = true;
    haveSyllableInLine = true;
  }
  _require(haveSyllable && !joining, 'missing or unfinished lyrics');
  flush();
  while (chordIndex < chords.length) {
    appendChord();
    betweenOnsets++;
  }
  flush();
  return (lines.join('\n'), betweenOnsets);
}

bool _near(num a, num b, [double tolerance = _beatTolerance]) =>
    (a - b).abs() <= tolerance;

bool _matches(RegExp regex, String text) =>
    regex.matchAsPrefix(text)?.end == text.length;

void _require(bool condition, String field) {
  if (!condition) throw FormatException('Invalid Songline $field');
}

String _string(
  Object? value,
  String field,
  int limit, {
  bool allowEmpty = false,
}) {
  _require(
    value is String &&
        value.length <= limit &&
        value.trim() == value &&
        (allowEmpty || value.isNotEmpty) &&
        !_controls.hasMatch(value) &&
        !_unpairedSurrogate.hasMatch(value),
    field,
  );
  return value as String;
}

num _number(Object? value, String field, num minimum, num maximum) {
  _require(
    value is num && value.isFinite && value >= minimum && value <= maximum,
    field,
  );
  return value as num;
}

int _integer(Object? value, String field, int minimum, int maximum) {
  _require(value is int && value >= minimum && value <= maximum, field);
  return value as int;
}

List<dynamic> _list(
  Object? value,
  String field,
  int limit, {
  bool allowEmpty = false,
}) {
  _require(
    value is List && value.length <= limit && (allowEmpty || value.isNotEmpty),
    field,
  );
  return value as List<dynamic>;
}

JsonMap _map(Object? value, String field) {
  _require(value is JsonMap, field);
  return value as JsonMap;
}
