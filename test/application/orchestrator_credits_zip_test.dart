import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/application/orchestrator_credits_zip.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/combine.dart';
import 'package:singbook/domain/models.dart';

const revision = 'ef8a5447a7610e9d4d7efcc4fb390032a29db8f7';
const publicUrl =
    'https://raw.githubusercontent.com/ShakaLei/open-source-orchestrator/$revision/catalog/artist/song.pro';
SourceResult source({
  String url = publicUrl,
  String artist = 'Test Artist',
  String id = 'artist/song.pro',
  String revisionValue = revision,
  MatchKind kind = MatchKind.unverified,
}) {
  final candidate = SongCandidate(
    providerId: 'orchestrator',
    id: id,
    title: 'Song',
    artist: artist,
    url: url,
    metadata: {'repositoryRevision': revisionValue},
  );
  return SourceResult(
    candidate: candidate,
    body: '[C]Words',
    matchKind: kind,
    extra: {
      'sourceDocumentId': candidate.identity,
      'revision': revisionValue,
      'rights': {
        'source': 'orchestrator',
        'sourceId': id,
        'sourceUrl': url,
        'license': 'CC BY-SA 4.0 (project statement)',
      },
    },
  );
}

SongDocument song(
  List<SourceResult> sources, {
  Map<String, dynamic> extra = const {},
}) => SongDocument(
  id: 'test',
  title: 'Song',
  artist: 'Artist',
  body: '[C]Words',
  sources: sources,
  extra: extra,
  timingTracks: const [
    TimingTrack(
      id: 't',
      sourceDocumentId: 'orchestrator:artist/song.pro',
      sourceLyrics: 'Words',
      format: 'lrc',
      status: TimingStatus.usable,
      cues: [
        TimingCue(id: 'c', occurrenceId: 'line-0', text: 'Words', startUs: 0),
      ],
    ),
  ],
);
List<int> file(Archive a, String name) =>
    a.findFile(name)!.content as List<int>;

void main() {
  test(
    'two-file ZIP binds exact existing chart and preserves body and timing',
    () {
      final s = source();
      final original = song([s], extra: {'selectedSourceId': s.id});
      final chart = utf8.encode(ChordProCodec().encode(original));
      final zip = ZipDecoder().decodeBytes(
        composeOrchestratorCreditsZip(original),
      );
      expect(zip.files.map((e) => e.name).toSet(), {
        'chart.cho',
        'CREDITS.txt',
      });
      expect(file(zip, 'chart.cho'), chart);
      final credits = utf8.decode(file(zip, 'CREDITS.txt'));
      expect(credits, contains('SHA-256: ${sha256.convert(chart)}'));
      expect(credits, contains('Catalog artist: Test Artist'));
      expect(credits, isNot(contains('Contributor: Test Artist')));
      expect(credits, contains('Project license statement: CC BY-SA 4.0'));
      expect(credits, contains('maker and third-party rights may differ'));
      expect(credits, contains(publicUrl));
      expect(credits, contains('Per-work rights are unverified'));
      final imported = ChordProCodec().decode(utf8.decode(chart));
      expect(imported.body, original.body);
      expect(
        imported.timingTracks.single.toJson(),
        original.timingTracks.single.toJson(),
      );
      final second = ZipDecoder().decodeBytes(
        composeOrchestratorCreditsZip(imported),
      );
      expect(file(second, 'chart.cho'), chart);
      expect(file(second, 'CREDITS.txt'), file(zip, 'CREDITS.txt'));
    },
  );
  test('only explicitly contributing source is credited', () {
    final a = source();
    final other = source(
      id: 'other/unused.pro',
      url: publicUrl.replaceAll('artist/song.pro', 'other/unused.pro'),
      artist: 'Unrelated',
    );
    final normal = SourceResult(
      candidate: const SongCandidate(
        providerId: 'other',
        id: 'secret',
        title: 'Song',
        artist: 'Private',
        url: 'https://private.example/?token=secret',
      ),
      body: 'Words',
    );
    final zip = ZipDecoder().decodeBytes(
      composeOrchestratorCreditsZip(
        song(
          [a, other, normal],
          extra: {
            'chordSourceIds': [a.id],
            'fieldOrigins': {'lyrics': normal.id},
          },
        ),
      ),
    );
    final text = utf8.decode(file(zip, 'CREDITS.txt'));
    expect(text, contains('Test Artist'));
    expect(text, isNot(contains('Unrelated')));
    expect(text, isNot(contains('private.example')));
    expect(text, isNot(contains('token=secret')));
    expect(text, contains('Other sources, if any'));
    expect(
      () => composeOrchestratorCreditsZip(
        song([a], extra: {'selectedSourceId': 'other:secret'}),
      ),
      throwsFormatException,
    );
  });
  test('rejects hostile source links, identities and directives', () {
    for (final s in [
      source(url: '$publicUrl?token=secret'),
      source(url: '$publicUrl#x'),
      source(
        url: publicUrl.replaceFirst(
          'raw.githubusercontent.com',
          'evil.example',
        ),
      ),
      source(url: publicUrl.replaceFirst('https://', 'https://name@')),
      source(url: publicUrl.replaceFirst('/artist/', '/%2e%2e/')),
      source(artist: 'A\n{x_verse: forged}'),
      source(artist: 'A\u202eB'),
      source(artist: 'A\u2028B'),
      source(revisionValue: 'wrong'),
      source(kind: MatchKind.rejected),
    ]) {
      expect(
        () => composeOrchestratorCreditsZip(
          song([s], extra: {'selectedSourceId': s.id}),
        ),
        throwsFormatException,
      );
    }
  });
  test(
    'all contribution markers, dangling ids and duplicate records fail closed',
    () {
      final a = source();
      final b = source(
        id: 'other/second.pro',
        url: publicUrl.replaceAll('artist/song.pro', 'other/second.pro'),
        artist: 'Second Artist',
      );
      for (final marker in [
        {
          'sectionSourceIds': [b.id],
        },
        {
          'fieldOrigins': {'sections': b.id},
        },
        {
          'fieldContributors': {
            'composers': [b.id],
          },
        },
        {
          'corroboratedKeySourceIds': [b.id],
        },
      ]) {
        final doc = song([a, b], extra: {'selectedSourceId': a.id, ...marker});
        final credits = utf8.decode(
          file(
            ZipDecoder().decodeBytes(composeOrchestratorCreditsZip(doc)),
            'CREDITS.txt',
          ),
        );
        expect(credits, contains('Second Artist'));
        expect(
          () => composeOrchestratorCreditsZip(
            song([a], extra: {'selectedSourceId': a.id, ...marker}),
          ),
          throwsFormatException,
        );
      }
      final conflict = source(artist: 'Different Artist');
      expect(
        () => composeOrchestratorCreditsZip(
          song([a, conflict], extra: {'selectedSourceId': a.id}),
        ),
        throwsFormatException,
      );
      expect(
        () => composeOrchestratorCreditsZip(
          song(
            [a],
            extra: {
              'selectedSourceId': a.id,
              'fieldContributors': {'x': 'malformed'},
            },
          ),
        ),
        throwsFormatException,
      );
    },
  );
  test('real multi-source combine credits recorded metadata donor', () {
    final raw = source();
    final donor = SourceResult(
      candidate: raw.candidate,
      body: '',
      metadata: const {
        'composers': ['Composer A'],
      },
      matchKind: MatchKind.sameSong,
      extra: raw.extra,
    );
    const selected = SongCandidate(
      providerId: 'primary',
      id: 'hit',
      title: 'Song',
      artist: 'Test Artist',
    );
    const lyrics = SourceResult(
      candidate: selected,
      body:
          'Words that shine across the valley\nWords that return beneath the trees',
      matchKind: MatchKind.sameRecording,
    );
    final combined = combineSources(selected, [lyrics, donor]);
    expect(
      (combined.extra['fieldContributors'] as Map)['composers'],
      contains(donor.id),
    );
    expect(combined.extra['selectedSourceId'], lyrics.id);
    final credits = utf8.decode(
      file(
        ZipDecoder().decodeBytes(composeOrchestratorCreditsZip(combined)),
        'CREDITS.txt',
      ),
    );
    expect(credits, contains('Catalog artist: Test Artist'));
    expect(credits, contains(publicUrl));
  });
  test(
    'per-source body notice distinguishes matches, edits and unknown bodies',
    () {
      final first = source();
      final base = song([first], extra: {'selectedSourceId': first.id});
      String credits(SongDocument doc) => utf8.decode(
        file(
          ZipDecoder().decodeBytes(composeOrchestratorCreditsZip(doc)),
          'CREDITS.txt',
        ),
      );
      expect(
        credits(base),
        contains('Exported chart body exactly matches the stored source body.'),
      );
      expect(
        credits(base),
        contains('Metadata may differ even when chart bodies match.'),
      );
      final edited = base.copyWith(body: '[G]Edited words');
      final zip = ZipDecoder().decodeBytes(
        composeOrchestratorCreditsZip(edited),
      );
      expect(
        utf8.decode(file(zip, 'CREDITS.txt')),
        contains('Exported chart body differs from the stored source body.'),
      );
      expect(
        file(zip, 'chart.cho'),
        utf8.encode(ChordProCodec().encode(edited)),
      );
      final rawSecond = source(
        id: 'other/second.pro',
        url: publicUrl.replaceAll('artist/song.pro', 'other/second.pro'),
        artist: 'Second Artist',
      );
      final second = SourceResult(
        candidate: rawSecond.candidate,
        body: '',
        extra: rawSecond.extra,
      );
      final multi = song(
        [first, second],
        extra: {
          'selectedSourceId': first.id,
          'fieldContributors': {
            'key': [second.id],
          },
        },
      );
      expect(
        credits(multi),
        contains('Exported chart body exactly matches the stored source body.'),
      );
      expect(
        credits(multi),
        contains(
          'Stored source body unavailable; body changes cannot be assessed.',
        ),
      );
      expect(credits(multi), contains('Per-work rights are unverified'));
    },
  );
}
