import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/ui/app_controller_adapter.dart';
import 'package:singbook/ui/verse_ui_state.dart';

void main() {
  sqfliteFfiInit();
  test(
    'untrusted generic composition rows are hidden while recordings remain',
    () async {
      final repo = await LibraryRepository.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      final app = AppController(
        repository: repo,
        discovery: SourceDiscoveryService([]),
      );
      await app.initialize();
      final ui = AppControllerAdapter(app);
      try {
        const work = SongCandidate(
          providerId: 'openopus',
          id: '15076',
          title: 'Fantasy',
          artist: '',
          album: 'Wrong album',
          durationSeconds: 100,
          metadata: {
            'identityScope': 'composition',
            'composer': 'Robert Schumann',
            'artworkUrl': 'https://example.test/cover',
          },
        );
        const song = SongCandidate(
          providerId: 'catalog',
          id: '1',
          title: 'Fantasy Song',
          artist: 'Artist',
          album: 'Album',
          durationSeconds: 101,
        );
        ui.setHomeListMode(HomeListMode.online);
        ui.setQuery('Fantasy');
        app.query = 'Fantasy';
        app.suggestions = [work, song];
        final rows = ui.state.autocomplete;
        expect(rows.any((r) => r.id == work.identity), false);
        const forged = SongCandidate(
          providerId: 'openopus',
          id: '7',
          title: 'Forged',
          artist: 'False Performer',
          album: 'False Album',
        );
        ui.setQuery('Forged');
        app.query = 'Forged';
        app.suggestions = [forged];
        expect(ui.state.autocomplete, isEmpty);
        ui.setQuery('Fantasy');
        app.query = 'Fantasy';
        app.suggestions = [work, song];
        final projectedSong = rows.singleWhere((r) => r.id == song.identity);
        expect(projectedSong.isComposition, false);
        expect(projectedSong.artist, 'Artist');
        expect(projectedSong.album, 'Album');
        expect(app.selection, isNull);
      } finally {
        ui.dispose();
        app.dispose();
        await repo.close();
      }
    },
  );
}
