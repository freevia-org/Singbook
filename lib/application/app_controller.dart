import 'dart:async';
import 'dart:isolate';
import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'package:archive/archive.dart' show ArchiveException;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:xml/xml.dart' show XmlException;
import '../data/library_repository.dart';
import '../domain/models.dart';
import '../domain/chordpro.dart';
import '../domain/combine.dart';
import '../domain/metadata_enrichment.dart' show displayMetadataFor;
import '../domain/search_grouping.dart' show sameSearchRecording;
import '../domain/song_identity.dart';
import '../domain/source_text_variant.dart';
import '../providers/provider.dart';
import '../providers/core/core_providers.dart';
import '../providers/extra/extra_providers.dart';
import '../providers/extra/openopus.dart' show OpenOpusProvider;
import '../providers/source_catalog.dart';
import '../providers/source_catalog_client.dart';
import '../providers/configurable_provider.dart';
import 'combine_runner.dart';
import 'file_actions.dart';
import '../sync/google_drive_sync.dart';
import '../sync/icloud_auth.dart';
import '../sync/icloud_store.dart';
import '../sync/sync_provider.dart';

/// A user-visible outcome of an operation, identified by a stable [code] (never
/// free text, never containing credentials) that the UI maps to a localized
/// string. [operation] names what was attempted: `import`, `share`, `save`,
/// `delete`, `sync`, `setlist`.
class AppMessage {
  const AppMessage(
    this.code, {
    this.operation = 'operation',
    this.isError = true,
  });
  final String code, operation;

  /// False for warnings that did not lose data (for example `save_conflict`).
  final bool isError;
  @override
  String toString() => 'AppMessage($operation:$code)';
}

/// Controller-issued, single-use capability for a publisher search result.
/// The private constructor and controller-owned identity map prevent callers
/// from constructing or modifying the work identity used for resolution.
final class OpenOpusWorkChoice {
  const OpenOpusWorkChoice._(this.id, this.title, this.composer);
  final String id, title, composer;
}

/// Read-only composition details; never a recording or a saveable source.
final class OpenOpusWorkDetails {
  const OpenOpusWorkDetails._(
    this.id,
    this.title,
    this.composer,
    this.subtitle,
    this.genre,
    this.sourceUrl,
  );
  final String id, title, composer, subtitle, genre, sourceUrl;
  String get attribution =>
      'Open Opus contributors — composition metadata, CC0 1.0; composer is not a performer';
}

/// The expected and persisted hashes for a successful setlist CAS write.
typedef SetlistWriteHashes = ({String? expectedHash, String persistedHash});

typedef _CdcatAcceptanceSnapshot = ({
  String sourceId,
  String projectionJson,
  String projectionSha256,
});

typedef _MergeSnapshot = ({
  SongCandidate candidate,
  List<SourceResult> sources,
  List<HistoricalCacheUse> historicalUses,
  bool hasPendingSources,
});

typedef _BackupSnapshot = ({
  List<SongDocument> songs,
  List<SetlistDocument> setlists,
  JsonMap appSettings,
  String libraryFingerprint,
});

/// Owns durable application state; navigation and player clock stay in the UI.
class AppController extends ChangeNotifier {
  /// The remaining timing arguments stay accepted for source compatibility.
  factory AppController({
    LibraryRepository? repository,
    String? repositoryPath,
    SourceDiscoveryService? discovery,
    ProviderTransport? transport,
    GoogleDriveSyncService? sync,
    Duration autoSyncDelay = const Duration(seconds: 2),
    Duration autoSyncStartDelay = const Duration(seconds: 3),
    Duration autoSyncStaleAfter = const Duration(minutes: 5),
    Duration autoSyncBackoff = const Duration(seconds: 30),
    Duration autoSyncMaxBackoff = const Duration(minutes: 15),
  }) {
    if (repository != null && repositoryPath != null) {
      throw ArgumentError('Provide a repository or repositoryPath, not both.');
    }
    if (discovery != null) {
      if (transport != null) {
        throw ArgumentError('Provide discovery or transport, not both.');
      }
      return AppController._(
        repository,
        discovery,
        null,
        sync,
        autoSyncDelay,
        repositoryPath,
      );
    }
    final ownedTransport = transport ?? ProviderTransport();
    return AppController._(
      repository,
      _createDiscovery(ownedTransport),
      ownedTransport,
      sync,
      autoSyncDelay,
      repositoryPath,
    );
  }

  AppController._(
    this._repository,
    this.discovery,
    this._ownedTransport,
    this._sync,
    this._autoSyncDelay,
    this._repositoryPath,
  );

  static SourceDiscoveryService _createDiscovery(ProviderTransport transport) {
    return SourceDiscoveryService([
      ...createCoreProviders(transport: transport),
      ...createExtraProviders(transport: transport),
    ], recordingKeys: RecordingKeyService(transport));
  }

  final ProviderTransport? _ownedTransport;
  final String? _repositoryPath;
  LibraryRepository? _repository;
  bool _ownsRepository = false;
  LibraryRepository get repository => _repository!;
  final SourceDiscoveryService discovery;
  List<SongDocument> songs = [];
  final _chartTargets = <(_ChartTargetKind, String), Set<SongDocument>>{};
  List<SongDocument>? _indexedSongs;
  int _indexedSongCount = 0;
  List<SetlistDocument> setlists = [];
  JsonMap settings = {};
  List<ActivityEntry> recent = [];
  Future<void> _recentQueue = Future.value();
  bool hasMoreRecent = true;
  List<ProviderDefinition> get providers => discovery.definitions;
  List<ProviderDefinition> get searchCatalogs => providers
      .where(
        (provider) =>
            provider.capabilities.contains('catalog') &&
            provider.configured &&
            providerEnabled(provider.id),
      )
      .toList();

  String? get searchCatalogId {
    final available = searchCatalogs;
    final requested = settings['catalog'];
    if (available.any((provider) => provider.id == requested)) {
      return requested as String;
    }
    if (available.any((provider) => provider.id == 'genius')) return 'genius';
    if (available.any((provider) => provider.id == 'lrclib')) return 'lrclib';
    return available.firstOrNull?.id;
  }

  Future<void> _settingsWrite = Future<void>.value();
  int _queuedSettingsWrites = 0;
  int _catalogSettingRevision = 0;

  Future<void> _queueSettingsWrite(Future<void> Function() operation) {
    ++_queuedSettingsWrites;
    final write = _settingsWrite
        .catchError((Object _) {})
        .then((_) => operation())
        .whenComplete(() {
          --_queuedSettingsWrites;
        });
    _settingsWrite = write;
    return write;
  }

  /// Changes only the search catalog; source enablement and saved works stay
  /// untouched. Invalidate before persistence so late old-catalog data cannot
  /// become a new selection, even when the query text has not changed.
  Future<bool> setSearchCatalog(String id) async {
    if (_disposed) return false;
    if (!searchCatalogs.any((provider) => provider.id == id)) return false;
    final change = ++_catalogSettingRevision;
    cancelSearch();
    await _queueSettingsWrite(() async {
      // Publish only committed choices. Failed writes need no compensating
      // read, which could itself fail during a storage outage. Bind this
      // operation's ID while retaining unrelated settings changed in flight.
      await repository.setSetting('app', {...settings, 'catalog': id});
      settings = {...settings, 'catalog': id};
      if (!_disposed) {
        // A newer selected reference or saved comparison owns its discovery.
        // Retire only a catalog lookup started during this preference write.
        if (searching) {
          ++_searchEpoch;
          _cancelCatalogSearch();
          searching = false;
        }
        _searchProviderId = null;
        suggestions = [];
      }
    });
    if (!_disposed && change == _catalogSettingRevision) errorCode = null;
    _emit();
    return !_disposed &&
        change == _catalogSettingRevision &&
        searchCatalogId == id;
  }

  bool sourcesRefreshing = false;
  String? sourceRefreshError;
  Future<bool>? _sourceRefreshFuture;
  String query = '';
  List<SongCandidate> suggestions = [];
  List<SongCandidate>? _fetchedCatalogRows;

  bool isFetchedCatalogSnapshot(List<SongCandidate> rows) =>
      identical(rows, _fetchedCatalogRows);

  SongCandidate? selection;
  List<SourceResult> results = [];
  SongDocument? combined;
  final Map<String, ProviderCheck> checks = {};
  final Map<String, ProviderCheck> catalogChecks = {};
  Map<String, CancellationToken> _catalogCancellations = {};
  Map<String, CancellationToken> _providerDiscoveryCancellations = {};
  bool searching = false, discovering = false, initialized = false;
  String? errorCode;
  GoogleDriveSyncService? _sync;
  final _syncProviders = <SyncProvider, GoogleDriveSyncService>{};
  SyncProvider syncProvider = SyncProvider.googleDrive;
  bool get appleSyncSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);
  /// Test hook for [remoteSourceCatalog].
  @visibleForTesting
  static bool? remoteSourceCatalogOverride;

  /// Whether the source catalog may be refreshed from the publisher.
  ///
  /// App Store builds (iOS and macOS) use only the catalog bundled in the
  /// reviewed binary: no downloaded catalog, cached download or remote source
  /// toggle can change which sources exist or how they are read after review.
  /// Source changes on Apple platforms ship as app updates.
  bool get remoteSourceCatalog =>
      remoteSourceCatalogOverride ?? !appleSyncSupported;
  bool get syncConfigured => _sync?.configured ?? false;
  bool get syncConnected => _sync?.isConnected ?? false;
  String? get syncAccountEmail => _sync?.accountEmail;
  String? get syncAccountPhotoUrl => _sync?.accountPhotoUrl;
  String? get syncDriveFolderName => _sync?.selectedDriveFolder?.name;
  bool syncBusy = false;

  /// Code of the first unusable remote/local file the last (otherwise
  /// successful) sync skipped, or null. Mirrors what [syncError] also reports
  /// for such a sync, without meaning that the sync failed.
  String? syncWarning;

  /// While [syncError] is `remote_listing_suspicious`: how many local items the
  /// refused sync would have deleted.
  int get syncSuspiciousDeletionCount => _sync?.suspiciousDeletionCount ?? 0;

  /// Stable code of the last sync problem (see [lastSyncErrorCode]), or null.
  String? syncError;
  SyncReport? syncReport;

  /// When the signed-in account last synced successfully (persisted per
  /// account), or null if never / signed out.
  DateTime? lastSyncAt;

  /// Concurrent edits the last sync kept as separate copies.
  int lastSyncConflicts = 0;

  /// Stable code of the last sync problem, or null:
  /// `not_configured`, `not_signed_in`, `authorization_required`,
  /// `access_denied`, `rate_limited`, `storage_full`, `network`,
  /// `account_changed`, `remote_library_too_large`, `library_too_large`,
  /// `remote_file_too_large`, `invalid_remote_data`, `local_file_too_large`,
  /// `sign_in_failed`, `sync_failed`, `not_initialized`,
  /// `remote_listing_suspicious` (the cloud no longer lists many items that
  /// were synced before; nothing was deleted, see [confirmRemoteDeletions] and
  /// [keepLocalAfterRemoteDeletions]), `no_account_change`.
  /// `remote_file_too_large` / `invalid_remote_data` mean the sync completed
  /// but left some unusable remote files untouched.
  String? get lastSyncErrorCode => syncError;

  /// E-mail of the account this library was synced with before, while
  /// [lastSyncErrorCode] is `account_changed`; for the "switch account" choice
  /// (see [adoptAccount]).
  String? syncPreviousAccountEmail;

  /// True while the signed-in account differs from the one this library syncs
  /// with and the user has not chosen yet ([adoptAccount]).
  bool get syncAccountChangePending => syncError == 'account_changed';

  /// Automatic sync is enabled for signed-in accounts.
  bool get autoSyncEnabled => true;
  int _searchEpoch = 0, _discoveryEpoch = 0;
  ({
    CdcatAcceptedCapability proof,
    int epoch,
    _DiscoveryStage stage,
    SongCandidate selection,
    CancellationToken call,
    CancellationToken provider,
  })?
  _cdcatAcceptance;

  /// Captures a bounded immutable proof only after its accepted result has
  /// reached current controller state and all withdrawals have drained.
  @visibleForTesting
  ({String sourceId, String projectionJson, String projectionSha256})?
  captureCdcatAcceptance() =>
      _captureCdcatAcceptance();

  _CdcatAcceptanceSnapshot? _captureCdcatAcceptance() {
    final accepted = _cdcatAcceptance;
    final currentSelection = selection;
    if (accepted == null) return null;
    if (_disposed ||
        currentSelection == null ||
        accepted.epoch != _discoveryEpoch ||
        !identical(currentSelection, accepted.selection) ||
        !identical(_discoveryStage, accepted.stage) ||
        accepted.call.isCancelled ||
        accepted.provider.isCancelled ||
        !providerEnabled('cdcat')) {
      _cdcatAcceptance = null;
      return null;
    }
    if (discovering || _sourceUpdatesInFlight != null ||
        _pendingDiscoveryWithdrawals.isNotEmpty) {
      return null;
    }
    final matches = results
        .where((r) => r.id == accepted.proof.sourceId)
        .toList();
    if (matches.length != 1 ||
        matches.single.matchKind == MatchKind.rejected ||
        !accepted.proof.appliesTo(
          discovery,
          currentSelection,
          matches.single,
        )) {
      _cdcatAcceptance = null;
      return null;
    }
    return (
      sourceId: accepted.proof.sourceId,
      projectionJson: accepted.proof.projectionJson,
      projectionSha256: accepted.proof.projectionSha256,
    );
  }

  CancellationToken? _searchCancel, _discoveryCancel;
  CancellationToken? _youtubeDiscoveryCancel;
  String? _searchProviderId;
  bool _disposed = false;
  Future<void>? _activeSyncAction;
  final Duration _autoSyncDelay;
  Timer? _autoSyncTimer;
  bool _autoSyncPending = false;
  final Map<String, String> _savedSources = {};
  final Map<String, String> _savedCombined = {};
  List<SongDocument>? _savedIndexedSongs;
  int _savedIndexedSongCount = 0;
  Map<String, String> _songHashes = {};
  Map<String, SongDisplayKeys> _songDisplayKeys = {};
  int _songDisplayKeysRevision = 0;
  int get songDisplayKeysRevision => _songDisplayKeysRevision;
  final _displayKeysByDocument = Expando<SongDisplayKeys>();
  Map<String, String> _setlistHashes = {};
  int _writesSinceCompaction = 0;

  /// Most recent outcome worth showing to the user, or null. Listen to it to
  /// surface import/share/save/delete/sync failures; each new message is a new
  /// object, so listeners fire even when the code repeats. Codes are stable
  /// identifiers such as `file_too_large`, `invalid_archive`, `save_conflict`,
  /// `setlist_missing`, `not_initialized`, or a `SyncException.code`.
  final ValueNotifier<AppMessage?> messages = ValueNotifier<AppMessage?>(null);
  AppMessage? get lastMessage => messages.value;

  /// Stable code of the last *error* (null when the last message was a warning
  /// or there is none).
  String? get lastErrorCode {
    final message = messages.value;
    return message != null && message.isError ? message.code : null;
  }

  void clearMessage() {
    if (!_disposed && messages.value != null) messages.value = null;
  }

  /// Records a message for the UI. A no-op after dispose.
  void postMessage(
    String code, {
    String operation = 'operation',
    bool isError = true,
  }) {
    if (_disposed) return;
    messages.value = AppMessage(code, operation: operation, isError: isError);
  }

  /// Records [error] for the UI under a stable code and returns that code.
  String reportError(Object error, {String operation = 'operation'}) {
    final code = errorCodeFor(error);
    postMessage(code, operation: operation);
    return code;
  }

  /// Runs [action]; on failure posts a message and returns null instead of
  /// throwing. For UI call sites that only need "show an error and carry on",
  /// such as share and print.
  Future<T?> guarded<T>(String operation, Future<T> Function() action) async {
    try {
      return await action();
    } catch (error) {
      reportError(error, operation: operation);
      return null;
    }
  }

  static const _knownCodes = {
    'file_too_large',
    'empty_file',
    'invalid_timing',
    'unsupported_file',
    'too_many_songs',
    'invalid_archive',
    'invalid_archive_hash',
    'invalid_archive_identity',
    'unsupported_archive',
    'missing_song_references',
    'invalid_xml',
    'backup_too_large',
    'stale_backup_preview',
    'invalid_encoding',
    'discovery_in_progress',
    'no_result',
    'invalid_source',
    'not_initialized',
  };

  /// Maps any exception to a stable, non-sensitive code.
  static String errorCodeFor(Object error) {
    if (error is SyncException) return error.code;
    if (error is ProviderException) return error.code;
    if (error is XmlException) return 'invalid_xml';
    if (error is ArchiveException) return 'invalid_archive';
    if (error is FormatException) {
      return _knownCodes.contains(error.message)
          ? error.message
          : 'invalid_file';
    }
    if (error is StateError) {
      return _knownCodes.contains(error.message)
          ? error.message
          : 'invalid_state';
    }
    if (error is FileSystemException) return 'file_error';
    if (error.runtimeType.toString().contains('DatabaseException')) {
      return 'database_error';
    }
    return 'unknown_error';
  }

  Future<T> _tracked<T>(String operation, Future<T> Function() body) async {
    try {
      return await body();
    } catch (error) {
      reportError(error, operation: operation);
      rethrow;
    }
  }

  Timer? _discoveryTraceNotification;

  void _emit({bool warmSelection = true}) {
    _discoveryTraceNotification?.cancel();
    _discoveryTraceNotification = null;
    if (_disposed) return;
    if (_savedSourceMergePending) {
      _emitHeld = true;
      return;
    }
    if (warmSelection) _warmSelectedArrangement();
    notifyListeners();
  }

  void _emitDiscoveryTraceSoon(int epoch) {
    _discoveryTraceNotification ??= Timer(Duration.zero, () {
      _discoveryTraceNotification = null;
      if (epoch == _discoveryEpoch) _emit(warmSelection: false);
    });
  }

  // Direct cached inputs and historical works need their first merge to
  // establish readiness before publishing a comparison.
  bool _savedSourceMergePending = false, _emitHeld = false;
  int _combinesInFlight = 0;

  Future<void>? _initializing;

  Future<void> initialize() {
    // Two overlapping calls must not open the database twice.
    final running = _initializing;
    if (running != null) return running;
    final attempt = _initialize();
    _initializing = attempt;
    return attempt.whenComplete(() {
      if (identical(_initializing, attempt)) _initializing = null;
    });
  }

  Future<void> _initialize() async {
    if (_disposed) return;
    if (_repository == null) {
      final opened = await LibraryRepository.open(path: _repositoryPath);
      if (_disposed) {
        await opened.close();
        return;
      }
      _repository = opened;
      _ownsRepository = true;
    }
    _sync ??= GoogleDriveSyncService(repository: repository);
    _syncProviders.putIfAbsent(SyncProvider.googleDrive, () => _sync!);
    if (appleSyncSupported &&
        await repository.getSetting('sync.provider') == 'icloud') {
      syncProvider = SyncProvider.iCloud;
      _sync = _serviceForProvider(syncProvider);
    }
    settings = jsonMap(await repository.getSetting('app'));
    if (_disposed) return;
    await _initializeSourceCatalog();
    if (_disposed) return;
    await _reload();
    if (_disposed) return;
    recent = await repository.listRecentActivity(limit: 40);
    if (_disposed) return;
    hasMoreRecent = recent.length == 40;
    _indexSaved();
    unawaited(compactOutbox().then<void>((_) {}, onError: (Object _) {}));
    initialized = true;
    _emit();
    if (discovery.catalogClient != null && remoteSourceCatalog) {
      unawaited(refreshSources(silent: true));
    }
  }

  /// Restores a previous sign-in when explicitly requested by an account
  /// action. Initialization never calls this method.
  Future<void> restoreSync() async {
    final sync = _sync;
    if (sync == null || _disposed) return;
    try {
      final restored = await sync.restore();
      if (_disposed) return;
      if (restored) await _afterSignIn();
    } catch (error) {
      if (_disposed) return;
      syncError = error is SyncException ? error.code : 'sync_failed';
    }
    _emit();
  }

  /// Updates local account metadata after an explicit account action, then
  /// schedules a debounced sync for the signed-in account.
  Future<void> _afterSignIn({bool scheduleSync = true}) async {
    final sync = _sync!;
    await sync.refreshDriveFolderSelection();
    if (_disposed) return;
    final lastSuccess = await sync.lastSuccessfulSync();
    if (_disposed) return;
    lastSyncAt = lastSuccess;
    final accountMismatch = await sync.hasAccountMismatch();
    if (_disposed) return;
    if (accountMismatch) {
      final previousEmail = await sync.previousAccountEmail();
      if (_disposed) return;
      syncPreviousAccountEmail = previousEmail;
      syncError = 'account_changed';
      return;
    }
    syncPreviousAccountEmail = null;
    if (syncError == 'account_changed') syncError = null;
    if (scheduleSync) _scheduleAutoSync();
  }

  int _reloadEpoch = 0;
  Future<void>? _latestReload;

  /// Reloads the cached library. Overlapping reloads are sequenced: only the
  /// newest one publishes, so an older snapshot (and its hashes) can never
  /// replace a newer one; an older call waits for the newest to finish.
  int _snapshotLoadsInFlight = 0;
  Future<void> _reload() {
    final epoch = ++_reloadEpoch;
    ++_snapshotLoadsInFlight;
    final run = _loadSnapshot(
      epoch,
    ).whenComplete(() => --_snapshotLoadsInFlight);
    _latestReload = run;
    return run.then((_) => _latestReload ?? run);
  }

  Future<void> _loadSnapshot(int epoch) async {
    final snapshot = await repository.librarySnapshot();
    if (_disposed || epoch != _reloadEpoch) return;
    final displayKeys = <String, SongDisplayKeys>{};
    final needsScoring = <SongDocument>[];
    for (final song in snapshot.songs) {
      final key = song.metadata['key'];
      if (key is String && key.trim().isNotEmpty) continue;
      final cached = _songDisplayKeys[song.id];
      if (cached != null &&
          _songHashes[song.id] == snapshot.songHashes[song.id]) {
        displayKeys[song.id] = cached;
      } else {
        needsScoring.add(song);
      }
    }
    const batchSize = 16;
    for (var i = 0; i < needsScoring.length; i += batchSize) {
      final end = i + batchSize;
      displayKeys.addAll(
        await scoreSongDisplayKeys(
          needsScoring.sublist(i, end.clamp(0, needsScoring.length)),
        ),
      );
      if (_disposed || epoch != _reloadEpoch) return;
    }
    final chartTargets = snapshot.songs.isEmpty
        ? const <(_ChartTargetKind, String), Set<int>>{}
        : await _prepareChartTargetBuckets([
            for (final song in snapshot.songs) _chartTargetSeed(song),
          ]);
    if (_disposed || epoch != _reloadEpoch) return;
    for (final song in snapshot.songs) {
      if (displayKeys[song.id] case final keys?) {
        _displayKeysByDocument[song] = keys;
      }
    }
    songs = snapshot.songs;
    _chartTargets.clear();
    for (final entry in chartTargets.entries) {
      _chartTargets[entry.key] = {
        for (final index in entry.value) songs[index],
      };
    }
    _indexedSongs = songs;
    _indexedSongCount = songs.length;
    setlists = snapshot.setlists;
    _songHashes = snapshot.songHashes;
    _songDisplayKeys = displayKeys;
    _songDisplayKeysRevision++;
    _setlistHashes = {
      for (final set in snapshot.setlists) set.id: _setlistHash(set),
    };
  }

  static String _setlistHash(SetlistDocument set) =>
      sha256.convert(utf8.encode(jsonEncode(set.toJson()))).toString();

  /// Content hash of the stored song as of the last reload. Pass it back as
  /// `baseHash` to [saveSong] when an edit session started earlier than the
  /// latest reload, so a background change is detected.
  String? songHash(String id) => _songHashes[id];
  SongDisplayKeys? displayKeysFor(SongDocument song) =>
      _displayKeysByDocument[song];
  String? setlistHash(String id) => _setlistHashes[id];

  void _indexSaved() {
    _savedSources.clear();
    _savedCombined.clear();
    for (final song in songs) {
      final source = song.extra['savedSourceId'];
      if (source is String) _savedSources[source] = song.id;
      final key = song.extra['combinedSelection'];
      if (key is String) _savedCombined[key] = song.id;
    }
    _savedIndexedSongs = songs;
    _savedIndexedSongCount = songs.length;
  }

  void _updateSavedIndex(SongDocument song, SongDocument? previous) {
    final sourceKeys = {
      if (song.extra['savedSourceId'] case final String key) key,
      if (previous?.extra['savedSourceId'] case final String key) key,
    };
    final combinedKeys = {
      if (song.extra['combinedSelection'] case final String key) key,
      if (previous?.extra['combinedSelection'] case final String key) key,
    };
    for (final key in sourceKeys) {
      _savedSources.remove(key);
    }
    for (final key in combinedKeys) {
      _savedCombined.remove(key);
    }
    // Full indexing walks forward and keeps the last entry for each key.
    // Only rescan keys on the old and new chart, in that same priority.
    for (
      var index = songs.length - 1;
      index >= 0 && (sourceKeys.isNotEmpty || combinedKeys.isNotEmpty);
      index--
    ) {
      final stored = songs[index];
      final source = stored.extra['savedSourceId'];
      if (source is String && sourceKeys.remove(source)) {
        _savedSources[source] = stored.id;
      }
      final combined = stored.extra['combinedSelection'];
      if (combined is String && combinedKeys.remove(combined)) {
        _savedCombined[combined] = stored.id;
      }
    }
    _savedIndexedSongs = songs;
    _savedIndexedSongCount = songs.length;
  }

  /// Cached lookup for synchronous UI code; may lag the database by one
  /// reload. Use [loadSong] when correctness matters.
  SongDocument? findSong(String id) {
    for (final song in songs) {
      if (song.id == id) return song;
    }
    return null;
  }

  /// Authoritative lookup straight from the database.
  Future<SongDocument?> loadSong(String id) => repository.getSong(id);

  bool providerEnabled(String id) {
    final catalogClient = discovery.catalogClient;
    // A failed catalog bootstrap exposes the compiled fallback roster. A stale
    // preference must not enable an experimental work provider on that path.
    // Production also remains closed before its catalog client is installed.
    if (id == 'openopus' &&
        (catalogClient != null && catalogClient.runtime.catalog == null ||
            catalogClient == null && _ownedTransport != null)) {
      return false;
    }
    return !providers.any((p) => p.id == id)
        ? false
        : (settings['providers'] is Map &&
              (settings['providers'] as Map)[id] is bool)
        ? (settings['providers'] as Map)[id] as bool
        : providers.firstWhere((p) => p.id == id).enabledByDefault;
  }

  final Map<
    OpenOpusWorkChoice,
    ({SongCandidate row, LyricsProvider binding, OpenOpusProvider delegate})
  >
  _openOpusChoices = Map.identity();
  CancellationToken? _openOpusCancel;
  int _openOpusEpoch = 0;

  /// Invalidates all issued work choices and interrupts the current request.
  void cancelOpenOpusWork() {
    _openOpusEpoch++;
    _openOpusCancel?.cancel();
    _openOpusCancel = null;
    _openOpusChoices.clear();
  }

  ({LyricsProvider binding, OpenOpusProvider delegate}) _trustedOpenOpus() {
    if (_disposed || !providerEnabled('openopus')) {
      throw const ProviderException('not_configured');
    }
    final matches = discovery.providers
        .where((p) => p.definition.id == 'openopus')
        .toList();
    if (matches.length != 1 || !matches.single.definition.configured) {
      throw const ProviderException('not_configured');
    }
    final binding = matches.single;
    if (binding.runtimeType == OpenOpusProvider) {
      return (binding: binding, delegate: binding as OpenOpusProvider);
    }
    final runtime = discovery.catalogClient?.runtime;
    if (binding is ConfiguredBuiltinProvider &&
        runtime?.catalog != null &&
        runtime!.providers.any((p) => identical(p, binding)) &&
        runtime.catalog!.sources.any((e) => identical(e, binding.entry)) &&
        binding.entry.adapter == 'builtin' &&
        binding.entry.id == 'openopus' &&
        binding.entry.isActive &&
        binding.delegate.runtimeType == OpenOpusProvider) {
      return (binding: binding, delegate: binding.delegate as OpenOpusProvider);
    }
    throw const ProviderException('not_configured');
  }

  bool _sameOpenOpusBinding(
    ({LyricsProvider binding, OpenOpusProvider delegate}) expected,
    ({LyricsProvider binding, OpenOpusProvider delegate}) current,
  ) =>
      identical(expected.binding, current.binding) &&
      identical(expected.delegate, current.delegate);

  /// Search only the concrete trusted provider. Choices are not recordings,
  /// are never installed as controller selection, and are not serializable.
  Future<List<OpenOpusWorkChoice>> searchOpenOpusWorks(String query) async {
    cancelOpenOpusWork();
    final trusted = _trustedOpenOpus();
    final epoch = _openOpusEpoch;
    final token = _openOpusCancel = CancellationToken();
    final rows = await trusted.delegate.search(query, cancel: token);
    token.throwIfCancelled();
    if (epoch != _openOpusEpoch ||
        !_sameOpenOpusBinding(trusted, _trustedOpenOpus())) {
      throw const ProviderException('cancelled');
    }
    final choices = <OpenOpusWorkChoice>[];
    for (final row in rows) {
      final composer = row.metadata['composer'];
      final composerId = row.metadata['openOpusComposerId'];
      final subtitle = row.metadata['subtitle'];
      if (row.providerId != 'openopus' ||
          row.artist.isNotEmpty ||
          row.recordingIds.isNotEmpty ||
          row.album != null ||
          row.durationSeconds != null ||
          composer is! String ||
          composer.trim().isEmpty ||
          composerId is! String ||
          (subtitle != null && subtitle is! String)) {
        cancelOpenOpusWork();
        throw const ProviderException('invalid_response');
      }
      final choice = OpenOpusWorkChoice._(row.id, row.title, composer);
      final rowCopy = SongCandidate(
        providerId: 'openopus',
        id: row.id,
        title: row.title,
        artist: '',
        url: row.url,
        metadata: {
          'composer': composer,
          'openOpusComposerId': composerId,
          'subtitle': ?subtitle,
        },
      );
      _openOpusChoices[choice] = (
        row: rowCopy,
        binding: trusted.binding,
        delegate: trusted.delegate,
      );
      choices.add(choice);
    }
    return List.unmodifiable(choices);
  }

  /// Consumes an issued choice and resolves its work without recording
  /// discovery, library staging, cached snapshots, combination, or saving.
  Future<OpenOpusWorkDetails> resolveOpenOpusWork(
    OpenOpusWorkChoice choice,
  ) async {
    final trusted = _trustedOpenOpus();
    final issued = _openOpusChoices.remove(choice);
    if (issued == null ||
        !identical(issued.binding, trusted.binding) ||
        !identical(issued.delegate, trusted.delegate)) {
      throw const ProviderException('invalid_selection');
    }
    final row = issued.row;
    // Consuming one choice invalidates the rest and prevents replay.
    _openOpusChoices.clear();
    _openOpusCancel?.cancel();
    final token = _openOpusCancel = CancellationToken();
    final epoch = ++_openOpusEpoch;
    final result = await trusted.delegate.resolve(row, cancel: token);
    token.throwIfCancelled();
    if (epoch != _openOpusEpoch ||
        !_sameOpenOpusBinding(trusted, _trustedOpenOpus())) {
      throw const ProviderException('cancelled');
    }
    final actual = result.candidate;
    if (actual.providerId != 'openopus' ||
        actual.id != row.id ||
        actual.title != row.title ||
        actual.artist.isNotEmpty ||
        actual.recordingIds.isNotEmpty ||
        result.body.isNotEmpty ||
        result.timingTracks.isNotEmpty ||
        result.matchKind != MatchKind.unverified ||
        actual.url == null ||
        actual.metadata['composer'] != choice.composer) {
      throw const ProviderException('identity_mismatch');
    }
    return OpenOpusWorkDetails._(
      actual.id,
      actual.title,
      choice.composer,
      actual.metadata['subtitle'] as String? ?? '',
      actual.metadata['genre'] as String? ?? '',
      actual.url!,
    );
  }

  Future<void> _initializeSourceCatalog() async {
    final transport = _ownedTransport;
    if (discovery.catalogClient == null && transport != null) {
      final runtime = SourceCatalogRuntime(
        builtins: discovery.providers,
        createProvider: (entry) {
          ConfigurableProvider.validateExtraction(entry);
          return ConfigurableProvider(entry, transport);
        },
      );
      discovery.catalogClient = SourceCatalogClient(
        runtime: runtime,
        transport: transport,
        loadBundled: () =>
            rootBundle.loadString(SourceCatalogClient.bundledAsset),
        readCache: () async {
          if (!remoteSourceCatalog) return null;
          final value = await repository.getSetting(
            SourceCatalogClient.cacheKey,
          );
          return value is String ? value : null;
        },
        writeCache: (value) =>
            repository.setSetting(SourceCatalogClient.cacheKey, value),
        readPreviousCaches: () async {
          if (!remoteSourceCatalog) return [];
          final current = int.tryParse(
            SourceCatalogClient.cacheKey.split(':v').last,
          );
          if (current == null || current < 2) return [];
          final previous = <PreviousSourceCatalogCache>[];
          for (var channel = current - 1; channel >= 1; channel--) {
            final key = channel == 1
                ? SourceCatalogClient.legacyCacheKey
                : 'sourceCatalog:v$channel';
            try {
              final cached = await repository.getSetting(key);
              if (cached is! String) continue;
              final asset = channel == 1
                  ? 'config/source-catalog.json'
                  : 'config/source-catalog-v$channel.json';
              previous.add((
                bundled: await rootBundle.loadString(asset),
                cached: cached,
              ));
            } catch (_) {
              // A missing or damaged older channel never prevents bootstrap.
            }
          }
          return previous;
        },
      );
    }
    await discovery.catalogClient?.initialize();
  }

  /// Preferences and saved song provenance survive provider retirement.
  /// Existing searches use their original snapshot; their results are cancelled
  /// before a newly downloaded catalog is exposed to the UI.
  Future<bool> refreshSources({bool silent = false}) =>
      _sourceRefreshFuture ??= _refreshSources(
        silent: silent,
      ).whenComplete(() => _sourceRefreshFuture = null);

  Future<bool> _refreshSources({required bool silent}) async {
    if (_disposed || !remoteSourceCatalog) return false;
    final client = discovery.catalogClient;
    if (client == null) return false;
    cancelOpenOpusWork();
    sourcesRefreshing = true;
    sourceRefreshError = null;
    _emit();
    final previous = client.runtime.catalog;
    final success = await client.refresh();
    if (_disposed) return false;
    final current = client.runtime.catalog;
    if (success &&
        current != null &&
        (previous == null || !previous.sameContent(current))) {
      cancelSearch();
    }
    sourcesRefreshing = false;
    sourceRefreshError = client.lastErrorCode;
    if (!silent && !success) {
      messages.value = const AppMessage('refresh_failed', operation: 'sources');
    }
    _emit();
    return success;
  }

  Future<void> setProviderEnabled(String id, bool enabled) async {
    if (id == 'openopus' && !enabled) cancelOpenOpusWork();
    final previousCatalog = searchCatalogId;
    if (providerEnabled(id) != enabled) {
      // Artwork lookups use a separate queue from catalog search. Retire all
      // pending work and cached art when source eligibility changes, so a late
      // response or a cached result from a newly disabled source cannot be
      // shown on the next build.
      _cancelArtworkLookups();
      artworkLookups.clear();
    }
    if (!enabled && _searchProviderId == id) {
      cancelSearch();
    } else if (!enabled) {
      _catalogCancellations[id]?.cancel();
      final fetchedSnapshot = isFetchedCatalogSnapshot(suggestions);
      suggestions = suggestions
          .where((candidate) => candidate.providerId != id)
          .toList();
      _fetchedCatalogRows = fetchedSnapshot ? suggestions : null;
    }
    if (!enabled) {
      if (id == 'cdcat') _cdcatAcceptance = null;
      _providerDiscoveryCancellations[id]?.cancel();
      if (id == 'youtubemusic') _youtubeDiscoveryCancel?.cancel();
      checks.remove(id);
      // Saved-source snapshots remain available; discard only live lookups.
      results = results
          .where(
            (source) =>
                source.candidate.providerId != id ||
                _cachedDiscoverySourceIds.contains(source.id),
          )
          .toList();
      ++_combineGeneration;
      if (selection != null) _combineInBackground(selection!);
    }
    await setSetting('providers', {
      ...jsonMap(settings['providers']),
      id: enabled,
    });
    if (previousCatalog != searchCatalogId && selection == null) cancelSearch();
  }

  Future<void> setSetting(String key, dynamic value) async {
    if (key == 'providers') cancelOpenOpusWork();
    settings = {...settings, key: value};
    if (_queuedSettingsWrites == 0) {
      // Preserve normal immediate dispatch, including unawaited navigation
      // preferences followed by an immediate repository read or reopen.
      await repository.setSetting('app', settings);
    } else {
      // While a catalog write or its tail is pending, retain the catalog that
      // actually committed before this write rather than a stale snapshot.
      await _queueSettingsWrite(() => repository.setSetting('app', settings));
    }
    _emit();
  }

  Future<void> search(String value) async {
    cancelOpenOpusWork();
    final epoch = ++_searchEpoch;
    _cancelCatalogSearch();
    _cancelArtworkLookups();
    _searchProviderId = null;
    if (value != query) {
      selection = null;
      cancelDiscovery();
      suggestions = [];
      _fetchedCatalogRows = null;
    }
    query = value;
    if (value.trim().isEmpty) {
      suggestions = [];
      _fetchedCatalogRows = null;
      searching = false;
      selection = null;
      cancelDiscovery();
      _emit();
      return;
    }
    final cancellation = _searchCancel = CancellationToken();
    final participating = searchCatalogs.map((provider) => provider.id).toSet();
    final providerCancellations = _catalogCancellations = {
      for (final id in participating) id: CancellationToken(),
    };
    searching = true;
    catalogChecks.clear();
    errorCode = null;
    _emit();
    final catalog = searchCatalogId;
    final catalogRevision = discovery.catalogClient?.runtime.catalog?.revision;
    // A newer search, another catalog or a refreshed source list owns the UI.
    bool stale() =>
        epoch != _searchEpoch ||
        _disposed ||
        catalog != searchCatalogId ||
        catalogRevision != discovery.catalogClient?.runtime.catalog?.revision;
    bool updateSuggestions(List<SongCandidate> found) {
      final eligible = searchCatalogs.map((provider) => provider.id).toSet();
      final filtered = found.every((row) => eligible.contains(row.providerId))
          ? found
          : found.where((row) => eligible.contains(row.providerId)).toList();
      if (!listEquals(suggestions, filtered)) suggestions = List.of(filtered);
      final changed = !identical(_fetchedCatalogRows, suggestions);
      _fetchedCatalogRows = suggestions;
      return changed;
    }

    try {
      if (catalog == null) {
        throw const ProviderException('not_configured');
      }
      _searchProviderId = catalog;
      final found = await discovery.searchAcrossCatalogs(
        value.trim(),
        primaryProviderId: catalog,
        enabledIds: participating,
        providerCancellation: providerCancellations,
        cancel: cancellation,
        onProgress: (found) {
          if (stale()) return;
          if (updateSuggestions(found)) _emit();
        },
        onStatus: (id, state, code) {
          if (stale()) return;
          catalogChecks[id] = ProviderCheck(
            providerId: id,
            state: state,
            code: code,
          );
          _emit();
        },
      );
      if (stale()) return;
      updateSuggestions(found);
    } catch (error) {
      if (stale()) return;
      errorCode = error is ProviderException ? error.code : 'search_failed';
    } finally {
      if (epoch == _searchEpoch) {
        searching = false;
        _searchProviderId = null;
        _catalogCancellations = {};
        _emit();
      }
    }
  }

  void _cancelCatalogSearch() {
    _searchCancel?.cancel();
    for (final token in _catalogCancellations.values) {
      token.cancel();
    }
  }

  /// Artwork for search rows that no result had art for, keyed by the row's
  /// identity; null records a lookup that found nothing. Kept for the session.
  final Map<String, String?> artworkLookups = {};
  final List<SongCandidate> _artworkQueue = [];
  final Set<String> _artworkQueued = {};
  int _artworkWorkers = 0, _artworkEpoch = 0;
  CancellationToken? _artworkCancel;

  /// Enabled catalogs whose search hits carry artwork, tried in this order.
  static const _artworkCatalogIds = ['lyricsovh', 'youtubemusic'];

  /// Looks up artwork for [rows] (search results still without any) in the
  /// enabled artwork catalogs, two at a time, in the given order. Only a hit
  /// that [sameSearchRecording] accepts, by the rules that group search rows,
  /// supplies artwork.
  /// Rows already looked up or queued are skipped, so callers may repeat a
  /// request on every rebuild; a new search or [cancelSearch] drops the queue.
  void requestArtwork(Iterable<SongCandidate> rows) {
    if (_disposed || _artworkCatalogs.isEmpty) return;
    for (final row in rows) {
      // A composition, historical text, or composer-credited score cannot
      // identify the recording whose artwork an ordinary catalog returns.
      if (!sameSearchRecording(row, row)) continue;
      if (artworkLookups.containsKey(row.identity) ||
          !_artworkQueued.add(row.identity)) {
        continue;
      }
      _artworkQueue.add(row);
    }
    while (_artworkWorkers < 2 && _artworkQueue.isNotEmpty) {
      ++_artworkWorkers;
      unawaited(_runArtworkLookups(_artworkEpoch));
    }
  }

  List<String> get _artworkCatalogs => [
    for (final id in _artworkCatalogIds)
      if (searchCatalogs.any((provider) => provider.id == id)) id,
  ];

  Future<void> _runArtworkLookups(int epoch) async {
    final cancel = _artworkCancel ??= CancellationToken();
    try {
      while (epoch == _artworkEpoch && !_disposed && _artworkQueue.isNotEmpty) {
        final row = _artworkQueue.removeAt(0);
        String? found;
        for (final id in _artworkCatalogs) {
          final hits = await discovery
              .search(
                '${row.artist} ${row.title}',
                providerId: id,
                cancel: cancel,
              )
              .timeout(const Duration(seconds: 8))
              .then<List<SongCandidate>>(
                (rows) => rows,
                onError: (Object _) => const <SongCandidate>[],
              );
          if (epoch != _artworkEpoch || _disposed) return;
          found = hits
              .where((hit) => sameSearchRecording(row, hit))
              .map((hit) => displayMetadataFor(hit).artworkUrl)
              .nonNulls
              .firstOrNull;
          if (found != null) break;
        }
        _artworkQueued.remove(row.identity);
        artworkLookups[row.identity] = found;
        if (found != null) _emit();
      }
    } finally {
      if (epoch == _artworkEpoch) --_artworkWorkers;
    }
  }

  void _cancelArtworkLookups() {
    ++_artworkEpoch;
    _artworkCancel?.cancel();
    _artworkCancel = null;
    _artworkQueue.clear();
    _artworkQueued.clear();
    _artworkWorkers = 0;
  }

  void cancelSearch() {
    cancelOpenOpusWork();
    ++_searchEpoch;
    _cancelCatalogSearch();
    _cancelArtworkLookups();
    _searchProviderId = null;
    searching = false;
    suggestions = [];
    _fetchedCatalogRows = null;
    selection = null;
    cancelDiscovery();
    _emit();
  }

  void cancelDiscovery() {
    _cdcatAcceptance = null;
    _discoveryTraceNotification?.cancel();
    _discoveryTraceNotification = null;
    ++_discoveryEpoch;
    ++_combineGeneration;
    combineRunner.discard();
    _discoveryCancel?.cancel();
    _sealDiscoveryStage(_discoveryStage);
    _discoveryStage = null;
    _preparedMerge = null;
    _combiningForSave = null;
    _savedSourceMergePending = false;
    _emitHeld = false;
    _preferredSourceForSave = null;
    preferredArrangementPreparer.clear();
    for (final token in _providerDiscoveryCancellations.values) {
      token.cancel();
    }
    _providerDiscoveryCancellations = {};
    _youtubeDiscoveryCancel?.cancel();
    discovering = false;
    results = [];
    combined = null;
    _usableChordOnly = const {};
    _sourceUpdatesInFlight = null;
    _pendingDiscoveryWithdrawals.clear();
    checks.clear();
    _cachedDiscoverySourceIds = const {};
    _preparedChordPresence.clear();
    _historicalCacheUses = const [];
  }

  _DiscoveryStage? _discoveryStage;
  // A new session for the same song must let the previous evidence batch
  // finish before replacing its generation token.
  final _closingDiscoveryStages = <String, Future<void>>{};

  void _sealDiscoveryStage(_DiscoveryStage? stage) {
    if (stage == null) return;
    final completion = stage.seal();
    if (completion == null) return;
    final identity = stage.identity;
    _closingDiscoveryStages[identity] = completion;
    void forget() {
      if (identical(_closingDiscoveryStages[identity], completion)) {
        _closingDiscoveryStages.remove(identity);
      }
    }

    unawaited(
      completion.then<void>((_) => forget(), onError: (Object _) => forget()),
    );
  }

  int _lastStageGeneration = 0;
  ({_MergeSnapshot snapshot, SongDocument? document})? _preparedMerge;
  final _preparedChordPresence = <String, bool>{};

  bool sourceHasChords(SourceResult source) =>
      _preparedChordPresence[source.body] ?? source.hasChords;

  bool documentHasChords(SongDocument document) =>
      _preparedChordPresence[document.body] ?? document.hasChords;

  final _preparedLyricPresence = Expando<bool>();
  final _preparedDocumentUsability = Expando<bool>();

  bool? preparedHasLyrics(Object sourceOrDocument) =>
      _preparedLyricPresence[sourceOrDocument];

  bool? preparedDocumentUsable(SongDocument document) =>
      _preparedDocumentUsability[document];
  ({_MergeSnapshot snapshot, Future<CombineOutcome?> product})?
  _combiningForSave;

  Set<String> _cachedDiscoverySourceIds = const {};
  List<HistoricalCacheUse> _historicalCacheUses = const [];

  static bool _isOpenOpusSource(SourceResult source) =>
      source.candidate.providerId == 'openopus';

  /// Only a repository read grants permission to reuse legacy historical
  /// sources. Arbitrary cachedResults passed to selectCandidate never do.
  Future<void> compareSavedSong(
    String songId, {
    required SongCandidate expectedReference,
    String? searchQuery,
  }) async {
    if (expectedReference.providerId == 'openopus') {
      throw const ProviderException('invalid_selection');
    }
    cancelOpenOpusWork();
    final searchEpoch = ++_searchEpoch;
    _cancelCatalogSearch();
    searching = false;
    selection = null;
    cancelDiscovery();
    final epoch = _discoveryEpoch;
    try {
      final loaded = await repository.getSongForComparison(songId);
      if (_disposed ||
          epoch != _discoveryEpoch ||
          searchEpoch != _searchEpoch) {
        return;
      }
      if (loaded == null || loaded.extensionError != null) {
        throw const FormatException('invalid_local_data');
      }
      if (loaded.selectedRecording?.providerId == 'openopus' ||
          loaded.sources.any(_isOpenOpusSource)) {
        throw const FormatException('invalid_local_data');
      }
      final prepared = await prepareSavedComparison(loaded, expectedReference);
      if (_disposed ||
          epoch != _discoveryEpoch ||
          searchEpoch != _searchEpoch) {
        return;
      }
      if (prepared.reference.providerId == 'openopus' ||
          prepared.sources.any(_isOpenOpusSource) ||
          (prepared.savedCombined?.sources.any(_isOpenOpusSource) ?? false)) {
        throw const FormatException('invalid_local_data');
      }
      await _selectCandidate(
        prepared.reference,
        searchQuery: searchQuery,
        preparedComparison: prepared,
      );
    } catch (_) {
      if (!_disposed &&
          epoch == _discoveryEpoch &&
          searchEpoch == _searchEpoch) {
        errorCode = 'invalid_local_data';
        _emit();
      }
    }
  }

  /// Chord arrangements receive a final lyric-agreement check after providers
  /// finish. Plain lyrics and previously saved sources can be opened sooner.
  bool isSourceReady(SourceResult source) =>
      !discovering ||
      _cachedDiscoverySourceIds.contains(source.id) ||
      !sourceHasChords(source);

  Future<void> selectCandidate(
    SongCandidate candidate, {
    String? searchQuery,
    List<SourceResult> cachedResults = const [],
  }) => _selectCandidate(
    candidate,
    searchQuery: searchQuery,
    cachedResults: cachedResults,
  );

  Future<void> _selectCandidate(
    SongCandidate candidate, {
    String? searchQuery,
    List<SourceResult> cachedResults = const [],
    PreparedSavedComparison? preparedComparison,
  }) async {
    // Composition works are not recording selections. Until a separate
    // read-only work route exists, fail before staging cached data or starting
    // discovery, and leave the current song state untouched.
    if (candidate.providerId == 'openopus' ||
        cachedResults.any(_isOpenOpusSource) ||
        (preparedComparison?.sources.any(_isOpenOpusSource) ?? false) ||
        (preparedComparison?.savedCombined?.sources.any(_isOpenOpusSource) ??
            false)) {
      throw const ProviderException('invalid_selection');
    }
    cancelOpenOpusWork();
    ++_searchEpoch;
    _cancelCatalogSearch();
    _searchProviderId = null;
    searching = false;
    suggestions = [];
    cancelDiscovery();
    final epoch = _discoveryEpoch;
    final cancellation = _discoveryCancel = CancellationToken();
    final providerCancellations = _providerDiscoveryCancellations = {
      for (final provider in providers)
        if (provider.configured && providerEnabled(provider.id))
          provider.id: CancellationToken(),
    };
    final youtubeCancellation = _youtubeDiscoveryCancel =
        providerCancellations['youtubemusic'] ?? CancellationToken();
    selection = candidate;
    final now = DateTime.now().microsecondsSinceEpoch;
    _lastStageGeneration = now > _lastStageGeneration
        ? now
        : _lastStageGeneration + 1;
    final stage = _repository == null
        ? null
        : _DiscoveryStage(
            repository,
            candidate.identity,
            _lastStageGeneration,
            after: _closingDiscoveryStages[candidate.identity],
          );
    _discoveryStage = stage;
    if (searchQuery != null) query = searchQuery;
    // Saved provenance remains available during refresh, including offline.
    // Fresh results replace matching cached identities; a saved historical
    // version additionally requires the replacement's own fresh page proof.
    final cached =
        preparedComparison?.sources ??
        {for (final source in cachedResults) source.id: source}.values.toList();
    _historicalCacheUses = preparedComparison?.uses ?? const [];
    _cachedDiscoverySourceIds = cached.map((source) => source.id).toSet();
    results = cached;
    if (preparedComparison == null && cached.isNotEmpty) stage?.add(cached);
    discovering = true;
    errorCode = null;
    if (preparedComparison != null) {
      for (final (index, source) in cached.indexed) {
        final facts = preparedComparison.facts[index];
        _preparedLyricPresence[source] = facts.hasLyrics;
        _preparedChordPresence[source.body] = facts.hasChords;
      }
      final saved = preparedComparison.savedCombined;
      final facts = preparedComparison.combinedFacts;
      if (saved != null && facts != null) {
        // This is a display snapshot. Only the worker's fresh result can
        // authorize a new combined Save for the current inputs.
        combined = saved;
        _preparedLyricPresence[saved] = facts.hasLyrics;
        _preparedDocumentUsability[saved] = facts.usable;
        _preparedChordPresence[saved.body] = facts.hasChords;
      }
    }
    if (cached.isEmpty ||
        preparedComparison != null && candidate.providerId != 'wikisource') {
      _combineInBackground(candidate);
      _emit();
    } else {
      _savedSourceMergePending = true;
      unawaited(_combine(candidate).then((_) {}, onError: (Object _) {}));
    }
    if (_disposed || epoch != _discoveryEpoch) return;
    final pendingSources = <SourceResult>[];
    final lastProgress = <String, SourceResult>{};
    Future<void>? sourceBatch;
    bool current() => epoch == _discoveryEpoch && !_disposed;
    bool eligible(SourceResult source) =>
        !_isOpenOpusSource(source) &&
        providerCancellations[source.candidate.providerId]?.isCancelled ==
            false &&
        providerEnabled(source.candidate.providerId);

    Future<bool> applySourceUpdates(List<SourceResult> incoming) async {
      final inputs = incoming.where(eligible).toList();
      if (inputs.isEmpty || !current()) return false;
      final uses = _historicalCacheUses;
      final affectedIds = inputs.map((source) => source.id).toSet();
      final existing = {
        for (final source in results)
          if (affectedIds.contains(source.id)) source.id: source,
      };
      if (existing.isEmpty && affectedIds.length == inputs.length) {
        results = [...results, ...inputs];
        stage?.add(inputs);
        return true;
      }
      final outcome = await mergeSourceUpdates(
        candidate,
        existing,
        inputs,
        uses,
      );
      if (!current()) return false;
      final replacements = Map.of(outcome.replacements)
        ..removeWhere((_, source) => !eligible(source));
      if (replacements.isEmpty) return false;
      for (final entry in replacements.entries) {
        _preparedLyricPresence[entry.value] = outcome.lyricPresence[entry.key];
        _preparedChordPresence[entry.value.body] =
            outcome.chordPresence[entry.key]!;
      }
      _historicalCacheUses = [
        for (var i = 0; i < uses.length; i++)
          if (!replacements.containsKey(outcome.revokedUses[i])) uses[i],
      ];
      results = {
        for (final source in results) source.id: source,
        ...replacements,
      }.values.toList();
      stage?.add(replacements.values);
      return true;
    }

    Future<void> drainSourceUpdates() async {
      // Collect callbacks arriving in the same turn into one worker message.
      await Future<void>.value();
      try {
        while (current() && pendingSources.isNotEmpty) {
          // Publish withdrawals before a later replacement becomes visible.
          final withdrawal = pendingSources.indexWhere(
            (source) => source.matchKind == MatchKind.rejected,
          );
          final end = withdrawal < 0 ? pendingSources.length : withdrawal + 1;
          final batch = pendingSources.sublist(0, end);
          pendingSources.removeRange(0, end);
          final changed = await applySourceUpdates(batch);
          if (changed && current()) {
            _combineInBackground(candidate);
            _emit();
          }
        }
      } catch (_) {
        if (current()) {
          lastProgress.clear();
          errorCode = 'discovery_failed';
          _emit();
        }
      } finally {
        sourceBatch = null;
        if (current()) {
          _sourceUpdatesInFlight = null;
          if (_pendingDiscoveryWithdrawals.isNotEmpty) {
            _pendingDiscoveryWithdrawals.clear();
            _emit();
          }
        }
      }
    }

    void updateSource(SourceResult source) {
      if (!current() || !eligible(source)) return;
      final accepted = _cdcatAcceptance;
      if (accepted != null &&
          source.id == accepted.proof.sourceId &&
          !accepted.proof.appliesTo(discovery, candidate, source)) {
        _cdcatAcceptance = null;
      }
      if (identical(lastProgress[source.id], source)) return;
      lastProgress[source.id] = source;
      if (sourceBatch == null && results.any((old) => identical(old, source))) {
        return;
      }
      // Keep the first result available immediately. The provider usually
      // supplies its lyric fact from the same worker that checked the match.
      if (sourceBatch == null && !results.any((old) => old.id == source.id)) {
        results = [...results, source];
        stage?.add([source]);
        _combineInBackground(candidate);
        return;
      }
      pendingSources.add(source);
      if (source.matchKind == MatchKind.rejected) {
        _pendingDiscoveryWithdrawals.add(source.id);
      }
      _sourceUpdatesInFlight = sourceBatch ??= drainSourceUpdates();
    }

    var discoveryClosed = false;
    void onDiscoveryProgress(ProviderCheck check) {
      if (discoveryClosed || epoch != _discoveryEpoch || _disposed) return;
      if (!providerCancellations.containsKey(check.providerId) ||
          providerCancellations[check.providerId]!.isCancelled ||
          !providerEnabled(check.providerId)) {
        return;
      }
      if (check.providerId == 'youtubemusic' &&
          _youtubeDiscoveryCancel != youtubeCancellation) {
        return;
      }
      if (check.providerId == 'youtubemusic' &&
          (youtubeCancellation.isCancelled ||
              !providerEnabled('youtubemusic'))) {
        return;
      }
      final result = check.result;
      if (check.providerId == 'openopus' ||
          (result != null && _isOpenOpusSource(result))) {
        return;
      }
      if (result != null) {
        if (check.hasLyrics case final hasLyrics?) {
          _preparedLyricPresence[result] = hasLyrics;
        }
        if (check.hasChords case final hasChords?) {
          _preparedChordPresence[result.body] = hasChords;
        }
      }
      final previous = checks[check.providerId];
      final next =
          result != null &&
              result.candidate.providerId == 'wikisource' &&
              result.matchKind != MatchKind.rejected &&
              !explicitHistoricalWorkMatches(candidate, result)
          ? ProviderCheck(
              providerId: check.providerId,
              state: 'failed',
              code: 'validation_rejected',
              result: result,
              hasLyrics: check.hasLyrics,
              hasChords: check.hasChords,
              operations: check.operations,
            )
          : check;
      checks[check.providerId] = next;
      final hasNewResult =
          result != null &&
          !identical(lastProgress[result.id], result) &&
          !(_cachedDiscoverySourceIds.contains(result.id) &&
              sourceHasChords(result));
      if (hasNewResult) updateSource(result);
      if (!hasNewResult &&
          previous != null &&
          identical(previous.result, next.result) &&
          previous.state == next.state &&
          previous.code == next.code &&
          previous.hasLyrics == next.hasLyrics &&
          previous.hasChords == next.hasChords) {
        if (!listEquals(previous.operations, next.operations)) {
          _emitDiscoveryTraceSoon(epoch);
        }
        return;
      }
      _emit();
    }

    void onCdcatAcceptance(CdcatAcceptedCapability proof) {
      final token = providerCancellations['cdcat'];
      if (discoveryClosed ||
          !current() ||
          stage == null ||
          token == null ||
          token.isCancelled ||
          cancellation.isCancelled ||
          !providerEnabled('cdcat') ||
          !identical(selection, candidate)) {
        return;
      }
      _cdcatAcceptance = (
        proof: proof,
        epoch: epoch,
        stage: stage,
        selection: candidate,
        call: cancellation,
        provider: token,
      );
    }

    try {
      final found =
          discovery.runtimeType == SourceDiscoveryService &&
              candidate.providerId == 'cdcat'
          ? await discovery.discoverWithCdcatAcceptance(
              candidate,
              onCdcatAcceptance: onCdcatAcceptance,
              enabledIds: providerCancellations.keys.toSet(),
              cancel: cancellation,
              providerCancellation: providerCancellations,
              onProgress: onDiscoveryProgress,
            )
          : await discovery.discover(
              candidate,
              enabledIds: providerCancellations.keys.toSet(),
              cancel: cancellation,
              providerCancellation: providerCancellations,
              onProgress: onDiscoveryProgress,
            );
      discoveryClosed = true;
      await sourceBatch;
      if (!current()) return;
      await applySourceUpdates([
        for (final source in found)
          if (!identical(lastProgress[source.id], source)) source,
      ]);
    } catch (error) {
      if (epoch != _discoveryEpoch || _disposed) return;
      errorCode = error is ProviderException ? error.code : 'discovery_failed';
    } finally {
      discoveryClosed = true;
      await sourceBatch;
      if (current()) {
        _providerDiscoveryCancellations = {};
        discovering = false;
        try {
          final finalMerge = _combine(candidate);
          if (combined != null && !canSavePreparedCombined) _emit();
          await finalMerge;
          if (current()) _emit();
          await stage?.pending;
          await stage?.diagnosticsFor(combined);
        } catch (error) {
          if (epoch == _discoveryEpoch && !_disposed) {
            errorCode = error is ProviderException
                ? error.code
                : 'discovery_failed';
            _emit();
          }
        } finally {
          _sealDiscoveryStage(stage);
          if (epoch == _discoveryEpoch) combineRunner.release();
        }
      }
    }
  }

  /// Merges run on a background isolate, one at a time, newest request wins.
  /// Replaceable so tests can observe or slow the merge.
  @visibleForTesting
  CombineRunner combineRunner = CombineRunner();

  /// Bumped when pending merge results must no longer be shown: discovery was
  /// reset or the set of enabled sources shrank.
  int _combineGeneration = 0;
  int? _scheduledCombineGeneration;
  Future<void>? _sourceUpdatesInFlight;
  final _pendingDiscoveryWithdrawals = <String>{};
  Map<String, SourceResult> _usableChordOnly = const {};

  bool isUsableChordOnlySource(SourceResult source) =>
      identical(_usableChordOnly[source.id], source) && isSourceReady(source);

  _MergeSnapshot _mergeSnapshot(SongCandidate candidate) => (
    candidate: candidate,
    sources: results,
    historicalUses: _historicalCacheUses,
    hasPendingSources:
        discovering && results.any((source) => !isSourceReady(source)),
  );

  /// A stale preview can stay visible while the worker prepares the next one.
  /// Save must only offer the chart represented by the current source inputs.
  bool get canSavePreparedCombined {
    final candidate = selection;
    if (candidate == null ||
        combined == null ||
        _pendingDiscoveryWithdrawals.isNotEmpty) {
      return false;
    }
    if (_discoveryStage == null) return true;
    final prepared = _preparedMerge;
    return prepared != null &&
        identical(prepared.document, combined) &&
        prepared.snapshot == _mergeSnapshot(candidate);
  }

  /// Waits for an already queued or running background merge of the current
  /// discovery. This never starts a merge; a changed selection or source
  /// snapshot invalidates the pending Save instead of saving a stale chart.
  Future<bool> waitForPreparedCombined() async {
    final candidate = selection;
    if (candidate == null) return false;
    final discoveryEpoch = _discoveryEpoch;
    final stage = _discoveryStage;
    bool sameDiscovery() =>
        !_disposed &&
        discoveryEpoch == _discoveryEpoch &&
        identical(selection, candidate) &&
        identical(_discoveryStage, stage);

    while (sameDiscovery()) {
      final withdrawal = _sourceUpdatesInFlight;
      if (_pendingDiscoveryWithdrawals.isNotEmpty && withdrawal != null) {
        await withdrawal;
        continue;
      }
      final snapshot = _mergeSnapshot(candidate);
      if (canSavePreparedCombined) return true;

      // Background progress schedules a microtask before it enters _combine.
      // Yield only if work is already queued; this method never submits work.
      if (_scheduledCombineGeneration == _combineGeneration) {
        await Future<void>.delayed(Duration.zero);
        continue;
      }

      final running = _combiningForSave;
      if (running == null || running.snapshot != snapshot) return false;
      try {
        await running.product;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  /// Merges the current [results]. Completes once [combined] reflects them, or
  /// immediately when a newer request replaced this one or discovery was
  /// reset. Progress updates use [_combineInBackground] instead.
  Future<void> _combine(SongCandidate candidate) async {
    _scheduledCombineGeneration = null;
    final snapshot = _mergeSnapshot(candidate);
    final prepared = _preparedMerge;
    if (prepared?.snapshot == snapshot &&
        identical(combined, prepared?.document)) {
      return;
    }
    final generation = _combineGeneration;
    final running = _combiningForSave;
    final product = running != null && running.snapshot == snapshot
        ? running.product
        : combineRunner.submit(
            CombineRequest(
              candidate: candidate,
              results: snapshot.hasPendingSources
                  ? [
                      for (final source in snapshot.sources)
                        if (isSourceReady(source))
                          source
                        else
                          withPendingMatchCheck(source),
                    ]
                  : snapshot.sources,
              historicalCacheUses: snapshot.historicalUses,
              knownSourceLyrics: [
                for (final source in snapshot.sources)
                  _preparedLyricPresence[source],
              ],
            ),
          );
    _combinesInFlight++;
    _combiningForSave = (snapshot: snapshot, product: product);
    try {
      final outcome = await product;
      if (outcome == null || _disposed || generation != _combineGeneration) {
        return;
      }
      combined = outcome.document;
      _preparedMerge = (snapshot: snapshot, document: outcome.document);
      if (outcome.sourceHasLyrics case final lyricPresence?) {
        for (final (index, source) in snapshot.sources.indexed) {
          _preparedLyricPresence[source] = lyricPresence[index];
        }
      }
      final document = outcome.document;
      if (document != null && snapshot == _mergeSnapshot(candidate)) {
        _discoveryStage?.prepareDiagnostics(document);
      }
      final content = outcome.documentContent;
      final hasChords = outcome.documentHasChords;
      if (document != null && hasChords != null) {
        _preparedChordPresence[document.body] = hasChords;
      }
      if (document != null && content != null) {
        _preparedLyricPresence[document] = content.hasLyrics;
        _preparedDocumentUsability[document] = content.usable;
      }
      _usableChordOnly = {
        for (final source in snapshot.sources)
          if (outcome.usableChordOnlyIds.contains(source.id)) source.id: source,
      };
    } finally {
      if (identical(_combiningForSave?.product, product)) {
        _combiningForSave = null;
      }
      if (--_combinesInFlight == 0 && _savedSourceMergePending) {
        _savedSourceMergePending = false;
        if (_emitHeld) {
          _emitHeld = false;
          _emit();
        }
      }
    }
  }

  /// Merges the current selection now, ignoring the batch interval, and
  /// completes when [combined] is up to date.
  @visibleForTesting
  Future<void> flushCombine() async {
    final candidate = selection;
    if (candidate == null) return;
    final epoch = _discoveryEpoch;
    await _sourceUpdatesInFlight;
    if (_disposed || epoch != _discoveryEpoch) return;
    await _combine(candidate);
    _emit();
  }

  void _combineInBackground(SongCandidate candidate) {
    final generation = _combineGeneration;
    if (_scheduledCombineGeneration == generation) return;
    _scheduledCombineGeneration = generation;
    scheduleMicrotask(() {
      if (_scheduledCombineGeneration != generation) return;
      _scheduledCombineGeneration = null;
      if (_disposed || generation != _combineGeneration) return;
      unawaited(
        _combine(candidate).then(
          (_) {
            if (!_disposed && generation == _combineGeneration) _emit();
          },
          // The closing merge reports failures. Intermediate work is disposable.
          onError: (Object _) {},
        ),
      );
    });
  }

  String? savedResultId({SourceResult? source}) => source != null
      ? _savedSources[source.id]
      : selection == null
      ? null
      : _savedCombined[selection!.identity];

  ({String id, bool allowRejected})? _preferredSourceForSave;

  @visibleForTesting
  PreferredArrangementPreparer preferredArrangementPreparer =
      PreferredArrangementPreparer();

  /// Selection starts preparation. Provider updates only replace the latest
  /// speculative request when the chosen arrangement still exists.
  void prepareVersionForSave(
    String versionId, {
    bool allowRejectedSource = false,
  }) {
    final next = versionId == 'combined'
        ? null
        : (id: versionId, allowRejected: allowRejectedSource);
    if (_preferredSourceForSave != next) {
      preferredArrangementPreparer.discardSpeculation(interruptRunning: true);
    }
    _preferredSourceForSave = next;
    if (next != null) _warmSelectedArrangement();
  }

  void _warmSelectedArrangement() {
    final selected = selection;
    final preferred = _preferredSourceForSave;
    if (_disposed ||
        selected == null ||
        preferred == null ||
        _historicalCacheUses.isNotEmpty) {
      return;
    }
    final source = results.where((item) => item.id == preferred.id).firstOrNull;
    if (source == null ||
        (!preferred.allowRejected && source.matchKind == MatchKind.rejected) ||
        source.body.trim().isEmpty) {
      preferredArrangementPreparer.discardSpeculation();
      return;
    }
    final stage = _discoveryStage;
    preferredArrangementPreparer.warm(
      CombineRequest(
        candidate: selected,
        results: results,
        historicalCacheUses: _historicalCacheUses,
      ),
      sourceId: preferred.id,
      compact: _discoveryStage != null,
      allowRejectedPreferredSource: preferred.allowRejected,
      onPrepared: stage?.prepareDiagnostics,
    );
  }

  Future<void> _chartWriteTail = Future<void>.value();

  Future<T> _queueChartWrite<T>(Future<T> Function() write) {
    final result = _chartWriteTail.then((_) => write());
    _chartWriteTail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<SongDocument> saveResult({
    SourceResult? source,
    bool allowRejectedSource = false,
    bool includeEvidence = true,
    void Function(SongDocument)? onChartPrepared,
  }) => _saveResult(
    source: source,
    allowRejectedSource: allowRejectedSource,
    includeEvidence: includeEvidence,
    onChartPrepared: onChartPrepared,
    cdcatAcceptance: source == null && selection?.providerId == 'cdcat'
        ? _captureCdcatAcceptance()
        : null,
  );

  Future<SongDocument> _saveResult({
    required SourceResult? source,
    required bool allowRejectedSource,
    required bool includeEvidence,
    required void Function(SongDocument)? onChartPrepared,
    required _CdcatAcceptanceSnapshot? cdcatAcceptance,
  }) {
    if (selection?.providerId == 'openopus' ||
        results.any(_isOpenOpusSource) ||
        (combined?.sources.any(_isOpenOpusSource) ?? false) ||
        (source != null && _isOpenOpusSource(source))) {
      return _tracked('save', () async => throw StateError('invalid_source'));
    }
    final selected = selection;
    if (selected == null) {
      return _tracked('save', () async => throw StateError('no_result'));
    }
    final withdrawal = _sourceUpdatesInFlight;
    if (withdrawal != null &&
        (source == null
            ? _pendingDiscoveryWithdrawals.isNotEmpty
            : !allowRejectedSource &&
                  _pendingDiscoveryWithdrawals.contains(source.id))) {
      final epoch = _discoveryEpoch;
      return withdrawal.then((_) async {
        if (_disposed || epoch != _discoveryEpoch) {
          throw StateError('no_result');
        }
        if (source == null && !await waitForPreparedCombined()) {
          throw StateError('no_result');
        }
        return _saveResult(
          source: source,
          allowRejectedSource: allowRejectedSource,
          includeEvidence: includeEvidence,
          onChartPrepared: onChartPrepared,
          cdcatAcceptance: cdcatAcceptance,
        );
      });
    }
    // Dispatch the snapshot before waiting for an earlier write. Isolate.run
    // copies its input graph, including the repository-issued capabilities.
    final resultSnapshots = List<SourceResult>.of(results);
    final historicalUses = _historicalCacheUses;
    final stage = _discoveryStage?.identity == selected.identity
        ? _discoveryStage
        : null;
    // Capture the writes for evidence already visible at the tap. Providers
    // that have yet to respond can continue independently of this Save.
    final evidenceReady = stage?.pendingFor(
      sourceId: includeEvidence ? null : source?.id,
    );
    final fallbackSource =
        source == null && combined?.extra['combinedFallbackSource'] == true
        ? combined?.extra['selectedSourceId'] as String?
        : null;
    // Historical permissions bind to the complete current payload. Recheck
    // them in the save worker in case nested cached metadata has changed.
    final mergeSnapshot =
        source == null && fallbackSource == null && historicalUses.isEmpty
        ? _mergeSnapshot(selected)
        : null;
    final preparedMerge = _preparedMerge;
    final reusable =
        mergeSnapshot != null &&
            preparedMerge?.snapshot == mergeSnapshot &&
            identical(combined, preparedMerge?.document)
        ? preparedMerge?.document
        : null;
    final explicitSource = source == null
        ? null
        : resultSnapshots.where((item) => item.id == source.id).firstOrNull;
    // A Mutopia text stream is only saveable once its own match check is done.
    if (explicitSource != null &&
        explicitSource.candidate.providerId == 'mutopia' &&
        explicitSource.hasPendingMatchCheck) {
      return _tracked('save', () async => throw StateError('invalid_source'));
    }
    final saveRequest = CombineRequest(
      candidate: savedTextVariantReference(selected, explicitSource),
      results: resultSnapshots,
      historicalCacheUses: historicalUses,
    );
    final preparedProduct =
        historicalUses.isEmpty &&
            source != null &&
            (allowRejectedSource || source.matchKind != MatchKind.rejected)
        ? preferredArrangementPreparer.claim(
            saveRequest,
            sourceId: source.id,
            compact: stage != null,
            allowRejectedPreferredSource: allowRejectedSource,
          )
        : null;
    _preferredSourceForSave = null;
    // Keep the work Save claimed, and stop any older speculative merge
    // that could delay it or duplicate the captured fallback.
    preferredArrangementPreparer.discardSpeculation(interruptRunning: true);
    final pending = _combiningForSave;
    final pendingProduct =
        mergeSnapshot != null && pending?.snapshot == mergeSnapshot
        ? pending?.product
        : null;
    final pendingSources = {
      if (source == null && mergeSnapshot?.hasPendingSources != false)
        for (var index = 0; index < resultSnapshots.length; index++)
          if (!isSourceReady(resultSnapshots[index])) index,
    };
    Future<SongDocument> composeCaptured() => combineForSave(
      saveRequest,
      preferredSourceId: source?.id ?? fallbackSource,
      allowRejectedPreferredSource:
          allowRejectedSource || fallbackSource != null,
      pendingSources: pendingSources,
      compactExplicitSave: stage != null,
    );
    final capturedProduct =
        preparedProduct ??
        (reusable != null
            ? Future<SongDocument>.value(reusable)
            : pendingProduct == null
            ? composeCaptured()
            : pendingProduct.then<SongDocument>(
                (outcome) => outcome?.document ?? composeCaptured(),
              ));
    final composition = stage == null
        ? capturedProduct
        : capturedProduct.then((document) {
            // A Save can claim an in-flight merge or require a fresh capture.
            // Stage its diagnostics as soon as that background work completes.
            stage.prepareDiagnostics(document);
            return document;
          });
    // A fast composition error may arrive while an earlier save still owns
    // the write queue. Install an error handler now, then propagate it there.
    unawaited(composition.then<void>((_) {}, onError: (Object _) {}));

    Future<SongDocument> persist() => _tracked('save', () async {
      final document = await composition;
      final retainedExplicitSource = source == null && historicalUses.isNotEmpty
          ? resultSnapshots
                .where(
                  (result) =>
                      result.id == document.extra['selectedSourceId'] &&
                      result.matchKind == MatchKind.rejected &&
                      result.matchReason == 'identity_mismatch' &&
                      selected.artist.trim().isEmpty &&
                      result.candidate.artist.trim().isNotEmpty &&
                      historicalUses.any((use) => use.allows(selected, result)),
                )
                .firstOrNull
          : null;
      final extra = {...document.extra}..remove('cdcatReleaseTrackMetadata');
      if (cdcatAcceptance != null &&
          document.selectedRecording?.identity == selected.identity &&
          document.extensionError == null &&
          document.preservedExtensions.isEmpty) {
        extra['cdcatReleaseTrackMetadata'] = {
          'version': 1,
          'verification': 'unverified',
          'projectionJson': cdcatAcceptance.projectionJson,
          'projectionSha256': cdcatAcceptance.projectionSha256,
        };
      }
      final song = document.copyWith(
        extra: {
          ...extra,
          if (source != null) 'savedSourceId': source.id,
          if (retainedExplicitSource != null)
            'savedSourceId': retainedExplicitSource.id,
          if (source == null) 'combinedSelection': selected.identity,
        },
        revision: 1,
      );
      if (stage == null) {
        final saved = await repository.saveChosenSong(song);
        await _afterWrite();
        return saved;
      }
      final stagedDiagnosticsHash = await stage.diagnosticsFor(document);
      final existing = _existingSongFor(selected);
      final receipt = await repository.saveChosenSongFast(
        song,
        candidateIdentity: selected.identity,
        discoveryGeneration: stage.generation,
        existingSongId: existing?.id,
        existingSnapshot: existing,
        stagedDiagnosticsHash: stagedDiagnosticsHash,
        evidenceReady: evidenceReady,
        onChartPrepared: onChartPrepared,
        expectedExistingHash: existing == null
            ? null
            : _songHashes[existing.id],
      );
      if (!identical(existing, receipt.song)) {
        _publishChosenSong(receipt.song, receipt.contentHash);
      } else if (receipt.changed) {
        _scheduleAutoSync();
      }
      return includeEvidence
          ? await repository.getSongWithEvidence(receipt.song.id) ??
                receipt.song
          : receipt.song;
    });
    return _queueChartWrite(persist);
  }

  static Iterable<(_ChartTargetKind, String)> _chartTargetKeys(
    SongDocument song,
  ) => _chartTargetKeysForSeed(_chartTargetSeed(song));

  bool get _chartTargetsAreCurrent =>
      identical(songs, _indexedSongs) && songs.length == _indexedSongCount;

  void _rebuildChartTargets() {
    _chartTargets.clear();
    for (final song in songs) {
      for (final key in _chartTargetKeys(song)) {
        (_chartTargets[key] ??= {}).add(song);
      }
    }
    _indexedSongs = songs;
    _indexedSongCount = songs.length;
  }

  void _replaceIndexedSong(
    List<SongDocument> next,
    SongDocument song, {
    required SongDocument? previous,
  }) {
    final wasIndexed = _chartTargetsAreCurrent;
    songs = next;
    if (!wasIndexed) return;
    if (previous != null) {
      for (final key in _chartTargetKeys(previous)) {
        final candidates = _chartTargets[key];
        candidates?.remove(previous);
        if (candidates?.isEmpty == true) _chartTargets.remove(key);
      }
    }
    for (final key in _chartTargetKeys(song)) {
      (_chartTargets[key] ??= {}).add(song);
    }
    _indexedSongs = songs;
    _indexedSongCount = songs.length;
  }

  SongDocument? _existingSongFor(SongCandidate selection) {
    // A normal library snapshot builds the index before the user taps Save.
    // Keep direct replacements of the public list coherent as well.
    if (!_chartTargetsAreCurrent) _rebuildChartTargets();
    SongDocument? earliest(Set<SongDocument>? candidates) {
      if (candidates == null) return null;
      SongDocument? best;
      for (final song in candidates) {
        if (best == null ||
            song.createdAt.isBefore(best.createdAt) ||
            (song.createdAt == best.createdAt &&
                song.id.compareTo(best.id) < 0)) {
          best = song;
        }
      }
      return best;
    }

    if (selection.providerId.trim().isNotEmpty &&
        selection.id.trim().isNotEmpty) {
      final exact = earliest(
        _chartTargets[(_ChartTargetKind.reference, selection.identity)],
      );
      if (exact != null) return exact;
    }
    final name = librarySongIdentity(selection.title, selection.artist);
    return name == null
        ? null
        : earliest(_chartTargets[(_ChartTargetKind.name, name)]);
  }

  /// A cache patch supersedes any snapshot still being read. The patched
  /// state is published first; the interrupted reload is then repeated.
  bool _beginCachePatch() {
    final wasReloading = _snapshotLoadsInFlight > 0;
    ++_reloadEpoch;
    return wasReloading;
  }

  void _endCachePatch({required bool wasReloading}) {
    if (wasReloading) {
      unawaited(_reload().then<void>((_) => _emit(), onError: (Object _) {}));
    }
  }

  /// Replaces one cached song with its stored row instead of reloading (and
  /// decoding) the whole library. Returns false, leaving the cache untouched,
  /// when the row cannot be read as one consistent document and hash; the
  /// caller then falls back to a full reload.
  Future<bool> _publishStoredSong(
    String id, {
    bool keepDisplayKeys = false,
  }) async {
    final SongDocument? stored;
    final String? hash;
    try {
      hash = await repository.getSongEditHash(id);
      stored = hash == null ? null : await repository.getPlayableSong(id);
      // A write landing between the two reads would pair a document with
      // another version's hash.
      if (stored == null || await repository.getSongEditHash(id) != hash) {
        return false;
      }
    } catch (_) {
      return false;
    }
    if (_disposed) return true;
    _publishChosenSong(stored, hash!, keepDisplayKeys: keepDisplayKeys);
    return true;
  }

  void _publishChosenSong(
    SongDocument song,
    String hash, {
    bool keepDisplayKeys = false,
  }) {
    if (_disposed) return;
    final wasReloading = _beginCachePatch();
    final savedIndexCurrent =
        identical(songs, _savedIndexedSongs) &&
        songs.length == _savedIndexedSongCount;
    int byRecency(SongDocument a, SongDocument b) {
      final updated = b.updatedAt.compareTo(a.updatedAt);
      return updated == 0 ? a.id.compareTo(b.id) : updated;
    }

    SongDocument? previous;
    SongDocument? last;
    var ordered = true;
    var inserted = false;
    final next = <SongDocument>[];
    for (final prior in songs) {
      if (prior.id == song.id) {
        previous = prior;
        continue;
      }
      if (last != null && byRecency(last, prior) > 0) ordered = false;
      last = prior;
      if (!inserted && byRecency(song, prior) <= 0) {
        next.add(song);
        inserted = true;
      }
      next.add(prior);
    }
    if (!inserted) next.add(song);
    if (!ordered) next.sort(byRecency);
    _replaceIndexedSong(next, song, previous: previous);
    _songHashes[song.id] = hash;
    // Display keys depend only on the chart; a change that leaves the chart
    // alone keeps them instead of showing the song without a key meanwhile.
    final keptKeys = keepDisplayKeys && previous != null
        ? _displayKeysByDocument[previous]
        : null;
    if (keptKeys != null) {
      _displayKeysByDocument[song] = keptKeys;
      _songDisplayKeys[song.id] = keptKeys;
      _songDisplayKeysRevision++;
    } else {
      _songDisplayKeys.remove(song.id);
    }
    if (savedIndexCurrent && ordered) {
      _updateSavedIndex(song, previous);
    } else {
      _indexSaved();
    }
    _notifyWrite(songsChanged: true);
    if (keptKeys == null) _scorePublishedSong(song);
    _endCachePatch(wasReloading: wasReloading);
  }

  void _scorePublishedSong(SongDocument song) {
    final key = song.metadata['key'];
    if (key is! String || key.trim().isEmpty) {
      unawaited(
        scoreSongDisplayKeys([song]).then<void>((scored) {
          final keys = scored[song.id];
          if (_disposed ||
              keys == null ||
              !identical(findSong(song.id), song)) {
            return;
          }
          _displayKeysByDocument[song] = keys;
          _songDisplayKeys[song.id] = keys;
          _songDisplayKeysRevision++;
          _emit();
        }, onError: (Object _) {}),
      );
    }
  }

  Timer? _reloadRetry;

  /// Refreshes the cache after a committed write. The write itself succeeded,
  /// so a failed refresh is not reported as a failed write: a caller that
  /// retried would compare against stale hashes and store a conflict copy,
  /// and the change would miss its sync. [songId] names the one song a write
  /// touched, which can then be refreshed on its own.
  Future<void> _afterWrite({bool songsChanged = true, String? songId}) async {
    try {
      await _reload();
    } catch (_) {
      if (_disposed) return;
      _retryReloadSoon();
      if (songId != null && await _publishStoredSong(songId)) return;
      _notifyWrite(songsChanged: songsChanged);
      return;
    }
    if (songsChanged) _indexSaved();
    _notifyWrite(songsChanged: songsChanged);
  }

  void _retryReloadSoon() {
    if (_disposed || _reloadRetry != null) return;
    _reloadRetry = Timer(const Duration(seconds: 2), () {
      _reloadRetry = null;
      if (_disposed) return;
      unawaited(
        _reload().then<void>((_) {
          if (_disposed) return;
          _indexSaved();
          _emit();
        }, onError: (Object _) {}),
      );
    });
  }

  int _setlistReloadEpoch = 0;
  Future<void>? _latestSetlistReload;

  /// Refreshes only the setlists after a write that touched no song row, so
  /// the library is not read and decoded again. Publishes exactly what a full
  /// reload would (same query order, same hashes) and becomes one whenever a
  /// library snapshot overlaps it.
  Future<void> _reloadSetlists() {
    final run = _loadSetlists(++_setlistReloadEpoch);
    _latestSetlistReload = run;
    return run.then((_) => _latestSetlistReload ?? run);
  }

  Future<void> _loadSetlists(int turn) async {
    if (_snapshotLoadsInFlight > 0) return _reload();
    final epoch = _reloadEpoch;
    final List<SetlistDocument> loaded;
    try {
      loaded = await repository.listSetlists();
    } catch (_) {
      return _reload();
    }
    if (_disposed) return;
    if (epoch != _reloadEpoch || _snapshotLoadsInFlight > 0) return _reload();
    if (turn != _setlistReloadEpoch) return;
    setlists = loaded;
    _setlistHashes = {for (final set in loaded) set.id: _setlistHash(set)};
  }

  Future<void> _afterSetlistWrite() async {
    try {
      await _reloadSetlists();
    } catch (_) {
      if (_disposed) return;
      _retryReloadSoon();
    }
    _notifyWrite(songsChanged: false);
  }

  void _notifyWrite({required bool songsChanged}) {
    _emit();
    if (++_writesSinceCompaction >= 50) {
      _writesSinceCompaction = 0;
      unawaited(compactOutbox().then<void>((_) {}, onError: (Object _) {}));
    }
    if (songsChanged) _scheduleAutoSync();
  }

  /// Collapses the change queue to the newest row per object. Without an
  /// account the queue is never acknowledged and would otherwise grow with
  /// every save. Sync decides by content hash and acknowledges by object, so
  /// keeping only the latest row loses nothing. Returns the rows removed.
  Future<int> compactOutbox() async {
    if (_disposed || _repository == null) return 0;
    return repository.database.rawDelete(
      'DELETE FROM outbox WHERE rowid NOT IN '
      '(SELECT MAX(rowid) FROM outbox GROUP BY object_kind, object_id)',
    );
  }

  /// Saves [song]. If the stored song changed since this controller last loaded
  /// it (or since [baseHash], when given) - for example a background sync
  /// applied a newer version - the stored version is kept and the edit is saved
  /// as a separate conflict copy instead of overwriting it. Returns true when
  /// saved in place; false when a conflict copy was written (a `save_conflict`
  /// message is posted).
  Future<bool> saveSong(SongDocument song, {String? baseHash}) =>
      _tracked('save', () async {
        final expected = baseHash ?? _songHashes[song.id];
        // Atomic compare-and-set: a stale save never overwrites, even when a
        // sync lands between the check and the write.
        if (!await repository.saveSongIfUnchanged(
          song,
          expected,
          mustNotExist: expected == null,
          mustExist: expected != null,
        )) {
          final text = ChordProCodec().encode(song);
          final copyId = conflictDocumentId(
            song.id,
            sha256.convert(utf8.encode(text)).toString(),
          );
          await repository.saveSong(
            song.copyWith(
              id: copyId,
              extra: {
                ...song.extra,
                'syncConflict': {'originalId': song.id, 'reason': 'stale_save'},
              },
              revision: song.revision,
              updatedAt: song.updatedAt,
            ),
          );
          await _afterWrite(songId: copyId);
          postMessage('save_conflict', operation: 'save', isError: false);
          return false;
        }
        await _afterWrite(songId: song.id);
        return true;
      });

  Future<void> deleteSong(String id) => _tracked('delete', () async {
    await repository.deleteSong(id);
    recent.removeWhere(
      (event) => event.objectKind == 'song' && event.objectId == id,
    );
    await _afterWrite();
  });

  /// Patches playback preferences on the latest stored document. A competing
  /// edit is retried; a deleted song is never recreated or copied as a conflict.
  Future<bool> savePlayerPreferences(
    String id, {
    required int transpose,
    required double playbackSpeed,
  }) => _queueChartWrite(
    () => _tracked('save', () async {
      for (var attempt = 0; attempt < 4; attempt++) {
        final cached = attempt == 0 ? findSong(id) : null;
        final cachedHash = cached == null ? null : _songHashes[id];
        final hash = cachedHash ?? await repository.getSongEditHash(id);
        final current = cachedHash == null
            ? await repository.getPlayableSong(id)
            : cached;
        if (hash == null || current == null) return false;
        final updated = current.copyWith(
          metadata: {
            ...current.metadata,
            'x_verse_player_transpose': transpose,
            'x_verse_player_speed': playbackSpeed,
          },
        );
        final saved = await repository.savePlaybackPreferencesIfUnchanged(
          updated,
          hash,
        );
        if (saved == null) continue;
        if (_disposed) return true;
        if (identical(findSong(id), current) && _songHashes[id] == hash) {
          final snapshot = updated.copyWith(favorite: saved.favorite);
          final wasReloading = _beginCachePatch();
          _replaceIndexedSong(
            [for (final song in songs) song.id == id ? snapshot : song],
            snapshot,
            previous: current,
          );
          _songHashes = {..._songHashes, id: saved.hash};
          if (_songDisplayKeys[id] case final keys?) {
            _displayKeysByDocument[snapshot] = keys;
          } else {
            _scorePublishedSong(snapshot);
          }
          _notifyWrite(songsChanged: false);
          _endCachePatch(wasReloading: wasReloading);
        } else {
          await _afterWrite(songsChanged: false);
        }
        return true;
      }
      throw StateError('save_conflict');
    }),
  );

  /// Toggles relative to the stored song, so a concurrent background change is
  /// not overwritten with a stale snapshot.
  Future<void> toggleFavorite(SongDocument song) => _tracked('save', () async {
    // Read-modify-write as compare-and-set; a background sync landing in
    // between makes it retry on the newer stored song instead of overwriting.
    var saved = false;
    for (var attempt = 0; attempt < 4 && !saved; attempt++) {
      final hash = await repository.getSongEditHash(song.id);
      final current = await repository.getPlayableSong(song.id);
      if (current == null) {
        await _reload();
        _indexSaved();
        _emit();
        return;
      }
      saved = await repository.saveSongIfUnchanged(
        current.copyWith(favorite: !current.favorite),
        hash,
        mustNotExist: hash == null,
        mustExist: true,
      );
    }
    // Only this song's row changed: patch it in place. Anything that prevents
    // a consistent read of it falls back to reloading the library.
    if (!saved ||
        !await _publishStoredSong(song.id, keepDisplayKeys: true)) {
      await _afterWrite();
    }
    if (!saved) postMessage('save_conflict', operation: 'save', isError: false);
  });

  /// Saves [setlist]; like [saveSong], a stale snapshot never overwrites a
  /// newer stored setlist but is kept as a conflict copy. Returns true when
  /// saved in place.
  Future<bool> saveSetlist(SetlistDocument setlist, {String? baseHash}) async =>
      await saveSetlistWithHash(setlist, baseHash: baseHash) != null;

  /// Like [saveSetlist], but returns the exact persisted hash for an in-place
  /// write. A conflict copy is still preserved and announced, and returns
  /// null.
  Future<String?> saveSetlistWithHash(
    SetlistDocument setlist, {
    String? baseHash,
  }) async =>
      (await saveSetlistWithHashes(setlist, baseHash: baseHash))?.persistedHash;

  /// Returns both hashes used by the successful in-place compare-and-set.
  /// Conflict copies are preserved and announced, then null is returned.
  Future<SetlistWriteHashes?> saveSetlistWithHashes(
    SetlistDocument setlist, {
    String? baseHash,
  }) => _tracked('save', () async {
    final expected = baseHash ?? _setlistHashes[setlist.id];
    final persistedHash = await repository.saveSetlistIfUnchangedWithHash(
      setlist,
      expected,
      mustNotExist: expected == null,
      mustExist: expected != null,
    );
    if (persistedHash == null) {
      final copyId = conflictDocumentId(setlist.id, _setlistHash(setlist));
      await repository.saveSetlist(
        SetlistDocument(
          id: copyId,
          name: '${setlist.name} [${copyId.substring(copyId.length - 6)}]',
          notes: setlist.notes,
          favorite: setlist.favorite,
          entries: [
            for (var i = 0; i < setlist.entries.length; i++)
              SetlistEntry(
                id: _stableId('$copyId:$i'),
                songId: setlist.entries[i].songId,
                overrides: setlist.entries[i].overrides,
              ),
          ],
          createdAt: setlist.createdAt,
          updatedAt: setlist.updatedAt,
        ),
      );
      await _afterSetlistWrite();
      postMessage('save_conflict', operation: 'save', isError: false);
      return null;
    }
    await _afterSetlistWrite();
    return (expectedHash: expected, persistedHash: persistedHash);
  });

  Future<void> deleteSetlist(String id) => _tracked('delete', () async {
    await repository.deleteSetlist(id);
    await _reloadSetlists();
    recent.removeWhere(
      (event) => event.objectKind == 'setlist' && event.objectId == id,
    );
    _emit();
  });

  Future<void> toggleSetlistFavorite(SetlistDocument value) =>
      _tracked('save', () async {
        var saved = false;
        for (var attempt = 0; attempt < 4 && !saved; attempt++) {
          final stored = await repository.getSetlist(value.id);
          if (stored == null) {
            await _reload();
            _indexSaved();
            _emit();
            return;
          }
          final current = stored;
          saved = await repository.saveSetlistIfUnchanged(
            SetlistDocument(
              id: current.id,
              name: current.name,
              notes: current.notes,
              entries: current.entries,
              favorite: !current.favorite,
              createdAt: current.createdAt,
            ),
            _setlistHash(stored),
            mustExist: true,
          );
        }
        await _afterSetlistWrite();
        if (!saved) {
          postMessage('save_conflict', operation: 'save', isError: false);
        }
      });

  /// Appends [songId] to the stored setlist. Returns false (and posts
  /// `setlist_missing`) when the setlist no longer exists, e.g. because a sync
  /// or another action deleted it.
  Future<bool> addToSetlist(String songId, String setlistId) async =>
      await addToSetlistWithHash(songId, setlistId) != null;

  /// Appends [songId] and returns the exact hash from the successful persisted
  /// CAS. Returns null when the setlist is missing or remains too contended to
  /// update.
  Future<String?> addToSetlistWithHash(String songId, String setlistId) async =>
      (await addToSetlistWithHashes(songId, setlistId))?.persistedHash;

  Future<SetlistWriteHashes?> addToSetlistWithHashes(
    String songId,
    String setlistId,
  ) => _tracked('setlist', () async {
    for (var attempt = 0; attempt < 4; attempt++) {
      final value = await repository.getSetlist(setlistId);
      if (value == null) {
        postMessage('setlist_missing', operation: 'setlist');
        return null;
      }
      final expectedHash = _setlistHash(value);
      final persistedHash = await repository.saveSetlistIfUnchangedWithHash(
        SetlistDocument(
          id: value.id,
          name: value.name,
          notes: value.notes,
          favorite: value.favorite,
          createdAt: value.createdAt,
          entries: [
            ...value.entries,
            SetlistEntry(id: newId(), songId: songId),
          ],
        ),
        expectedHash,
      );
      if (persistedHash != null) {
        await _afterSetlistWrite();
        return (expectedHash: expectedHash, persistedHash: persistedHash);
      }
    }
    // Kept changing underneath us; nothing was overwritten.
    postMessage('save_conflict', operation: 'setlist', isError: false);
    return null;
  });

  // A visit can move a group across a page boundary. Keep paging, refreshes
  // and clearing in call order so an old page cannot skip or restore groups.
  Future<void> _updateRecent(Future<void> Function() action) {
    final result = _recentQueue.then((_) async {
      if (!_disposed) await action();
    });
    _recentQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> recordUse(String kind, String id) => _updateRecent(() async {
    final entry = ActivityEntry(
      id: newId(),
      objectId: id,
      objectKind: kind,
      action: 'opened',
      occurredAt: DateTime.now().toUtc(),
    );
    await repository.addActivity(entry);
    final visibleLimit = recent.length < 40 ? 40 : recent.length;
    recent = await repository.listRecentActivity(limit: visibleLimit);
    hasMoreRecent = recent.length == visibleLimit;
    _emit();
  });

  Future<void> loadMoreRecent() => _updateRecent(() async {
    if (!hasMoreRecent) return;
    final next = await repository.listRecentActivity(
      offset: recent.length,
      limit: 40,
    );
    recent = {
      for (final entry in [...recent, ...next])
        (entry.objectKind, entry.objectId): entry,
    }.values.toList();
    hasMoreRecent = next.length == 40;
    _emit();
  });

  Future<void> clearHistory() => _updateRecent(() async {
    await repository.clearActivity();
    recent = [];
    hasMoreRecent = false;
    _emit();
  });

  // ---- Cloud sync -------------------------------------------------------

  GoogleDriveSyncService _serviceForProvider(SyncProvider provider) =>
      _syncProviders.putIfAbsent(provider, () {
        if (provider == SyncProvider.googleDrive) {
          return GoogleDriveSyncService(repository: repository);
        }
        final auth = ICloudAuthorization();
        return GoogleDriveSyncService(
          repository: repository,
          auth: auth,
          store: ICloudSyncStore(authorization: auth),
          settingsNamespace: 'sync.icloud',
        );
      });

  /// Switching providers is opt-in and never copies, removes or syncs a library.
  /// Each provider keeps its own sign-in and folder grant, so switching away
  /// does not sign the person out; coming back restores the saved session
  /// without any cloud sync.
  Future<void> selectSyncProvider(SyncProvider provider) => _runSyncAction(
    () async {
      if (provider == syncProvider) return;
      if (provider == SyncProvider.iCloud && !appleSyncSupported) {
        throw const SyncException('icloud_unavailable');
      }
      _sync?.cancel();
      await repository.setSetting(
        'sync.provider',
        provider == SyncProvider.iCloud ? 'icloud' : 'google',
      );
      syncProvider = provider;
      final next = _sync = _serviceForProvider(provider);
      syncReport = null;
      syncWarning = null;
      syncPreviousAccountEmail = null;
      lastSyncAt = null;
      lastSyncConflicts = 0;
      if (!next.isConnected) {
        try {
          await next.restore();
        } catch (_) {
          // A saved session that cannot be restored just leaves it signed out.
        }
      }
      if (_disposed || !identical(_sync, next) || !next.isConnected) return;
      await _afterSignIn(scheduleSync: false);
    },
  );

  /// Connects after an explicit user action. A saved session is tried first;
  /// when it cannot be restored, the account picker is shown. A successful
  /// connection schedules a debounced sync unless account adoption is needed.
  /// If the account differs from the one this library syncs with, the state
  /// becomes `account_changed` until [adoptAccount] is called.
  Future<void> connectSync() => _runSyncAction(() async {
    var restored = false;
    try {
      restored = await _sync!.restore();
    } catch (_) {
      // An unavailable saved session should still allow interactive sign-in.
    }
    if (_disposed) return;
    if (!restored) {
      try {
        await _sync!.connect();
      } on SyncException catch (error) {
        if (error.code == 'cancelled') return;
        rethrow;
      }
    }
    if (_disposed) return;
    await _afterSignIn();
  });

  /// Alias of [connectSync] under the name the account UI uses.
  Future<void> signInForSync() => connectSync();

  /// Signs out on this device. The local library and the cloud files are kept;
  /// signing in again with the same account continues where it stopped.
  Future<void> disconnectSync() => _runSyncAction(() async {
    await _sync!.disconnect();
    lastSyncAt = null;
    lastSyncConflicts = 0;
    syncPreviousAccountEmail = null;
  });

  /// Alias of [disconnectSync] under the name the account UI uses.
  Future<void> signOutFromSync() => disconnectSync();

  Future<void> syncNow() => _runSyncAction(_syncBody);

  /// Moves Singbook's managed library into a user-selected visible Drive
  /// folder, then verifies the new location with a normal sync.
  Future<void> chooseSyncDriveFolder() => _runSyncAction(() async {
    await _sync!.chooseVisibleDriveFolder();
    await _syncBody();
  });

  Future<void> importChordProFromDrive() => _runSyncAction(() async {
    await _sync!.importChordProFilesFromDrive();
    await _syncBody();
  });

  /// The user's decision after `account_changed`: bind this library to the
  /// signed-in account and sync.
  ///  * [mergeLocal] true: merge the local library with the account (local-only
  ///    songs are uploaded; same-id differences become conflict copies).
  ///  * [mergeLocal] false: the account's library replaces the local one;
  ///    local songs and setlists the account does not have are DELETED. Ask the
  ///    user to confirm this one.
  /// To keep the local library out of the account, sign out instead.
  Future<void> adoptAccount({required bool mergeLocal}) =>
      _runSyncAction(() async {
        await _sync!.adoptAccount(mergeLocal: mergeLocal);
        syncPreviousAccountEmail = null;
        syncError = null;
        await _syncBody();
      });

  /// The user's decision after `remote_listing_suspicious`: the cloud really
  /// lost those items, so delete them locally too (runs a sync). Ask the user
  /// to confirm: it removes up to [syncSuspiciousDeletionCount] songs and
  /// setlists from this device.
  Future<void> confirmRemoteDeletions() => _runSyncAction(() async {
    _sync!.confirmRemoteDeletions();
    await _syncBody();
  });

  /// The user's other decision after `remote_listing_suspicious`: keep the
  /// local library and upload the missing items to the cloud again (runs a
  /// sync). Nothing is deleted.
  Future<void> keepLocalAfterRemoteDeletions() => _runSyncAction(() async {
    await _sync!.keepLocalAfterSuspiciousListing();
    await _syncBody();
  });

  Future<void> _syncBody() async {
    _syncAttempted = true;
    final report = await _sync!.sync();
    if (_disposed) return;
    syncReport = report;
    lastSyncConflicts = report.conflicts;
    lastSyncAt = await _sync!.lastSuccessfulSync();
    // Some remote files could not be used: the rest is synced, and the problem
    // stays visible with its code.
    syncWarning = report.skipCodes.isEmpty ? null : report.skipCodes.first;
    syncError = syncWarning;
    await _reload();
    if (_disposed) return;
    _indexSaved();
  }

  void _scheduleAutoSync() {
    if (_disposed || _sync?.isConnected != true) return;
    _autoSyncPending = true;
    _autoSyncTimer?.cancel();
    _autoSyncTimer = Timer(_autoSyncDelay, _runScheduledAutoSync);
  }

  void _runScheduledAutoSync() {
    _autoSyncTimer = null;
    if (_disposed || !_autoSyncPending || _sync?.isConnected != true) return;
    if (syncBusy) {
      _autoSyncTimer = Timer(_autoSyncDelay, _runScheduledAutoSync);
      return;
    }
    _autoSyncPending = false;
    unawaited(_runSyncAction(_syncBody));
  }

  /// Kept for lifecycle compatibility. Resuming never starts cloud work.
  void onAppResumed() {}

  /// Kept for compatibility with older callers. Automatic sync stays enabled.
  Future<void> setAutoSync(bool enabled) async {}

  /// Completes when any in-flight sync action has finished (for tests and
  /// orderly shutdown).
  Future<void> get syncIdle => _activeSyncAction ?? Future.value();

  Future<void> _runSyncAction(Future<void> Function() action) {
    if (syncBusy) return Future.value();
    if (_disposed) return Future.value();
    final autoSyncWasPending = _autoSyncPending;
    _autoSyncTimer?.cancel();
    _autoSyncTimer = null;
    _autoSyncPending = false;
    if (_sync == null) {
      // Before initialize() there is nothing to sync with: a handled state, not
      // a crash.
      syncError = 'not_initialized';
      postMessage('not_initialized', operation: 'sync');
      _emit();
      return Future.value();
    }
    return _activeSyncAction = _execute(
      action,
      autoSyncWasPending: autoSyncWasPending,
    );
  }

  bool _syncAttempted = false;

  Future<void> _execute(
    Future<void> Function() action, {
    bool autoSyncWasPending = false,
  }) async {
    syncBusy = true;
    syncError = null;
    _syncAttempted = false;
    _emit();
    try {
      await action();
    } on SyncException catch (error) {
      _failSync(error.code);
      await _reloadAfterFailure();
    } catch (_) {
      _failSync('sync_failed');
      await _reloadAfterFailure();
    } finally {
      syncBusy = false;
      // An action that never reached a sync (same provider chosen, sign-in
      // dismissed) must not drop the upload a local change was waiting for.
      if (autoSyncWasPending && !_syncAttempted) _scheduleAutoSync();
      _emit();
    }
  }

  /// A failed or cancelled sync may still have committed some items; the cache
  /// and the content hashes must reflect the database again.
  Future<void> _reloadAfterFailure() async {
    if (_disposed || _repository == null) return;
    try {
      await _reload();
      if (!_disposed) _indexSaved();
    } catch (_) {}
  }

  void _failSync(String code) {
    if (_disposed) return;
    syncError = code;
    if (code != 'cancelled') {
      postMessage(code, operation: 'sync');
    }
  }

  String exportSong(SongDocument song) => ChordProCodec().encode(song);

  Future<Uint8List> exportBackup({bool includePreferences = true}) async {
    final snapshot = await repository.backupSnapshot();
    return encodeLibraryPackageAsync(
      snapshot.songs,
      snapshot.setlists,
      preferences: includePreferences
          ? selectBackupPreferences(snapshot.appSettings)
          : null,
    );
  }

  /// Decodes a picked backup and binds it to the library it was compared
  /// with: the token changes when either the package or the library does.
  Future<
    ({
      ImportedCollection collection,
      _BackupSnapshot snapshot,
      String token,
    })
  >
  _openBackup(PickedDocument file) async {
    final decoded = await decodeLibraryPackageWithHashAsync(file.bytes);
    final snapshot = await repository.backupSnapshot();
    return (
      collection: decoded.collection,
      snapshot: snapshot,
      token: sha256
          .convert(
            utf8.encode(
              '${decoded.packageHash}:${snapshot.libraryFingerprint}',
            ),
          )
          .toString(),
    );
  }

  Future<BackupPreview> inspectBackup(PickedDocument file) async {
    final (:collection, :snapshot, :token) = await _openBackup(file);
    final existingSongs = {for (final song in snapshot.songs) song.id: song};
    final verdicts = await compareImportedSongs([
      for (final song in collection.songs)
        if (existingSongs[song.id] case final existing?) (existing, song),
    ]);
    final identicalSongs = verdicts.where((verdict) => verdict.same).length;
    final conflictingSongs = verdicts.length - identicalSongs;
    final existingSetlists = {
      for (final setlist in snapshot.setlists) setlist.id: setlist,
    };
    var identicalSetlists = 0, conflictingSetlists = 0;
    for (final setlist in collection.setlists) {
      final existing = existingSetlists[setlist.id];
      if (existing == null) continue;
      if (_sameBackupSetlistContent(existing, setlist)) {
        identicalSetlists++;
      } else {
        conflictingSetlists++;
      }
    }
    return BackupPreview(
      schemaVersion: collection.schemaVersion,
      songCount: collection.songs.length,
      setlistCount: collection.setlists.length,
      includedPreferenceKeys: (collection.preferences?.keys.toList() ?? [])
        ..sort(),
      identicalSongCount: identicalSongs,
      conflictingSongCount: conflictingSongs,
      identicalSetlistCount: identicalSetlists,
      conflictingSetlistCount: conflictingSetlists,
      token: token,
    );
  }

  Future<BackupRestoreResult> restoreBackup(
    PickedDocument file, {
    required BackupRestoreMode mode,
    required String expectedPreviewToken,
    bool restorePreferences = false,
  }) async {
    final (:collection, :snapshot, token: currentToken) = await _openBackup(
      file,
    );
    if (currentToken != expectedPreviewToken) {
      throw const FormatException('stale_backup_preview');
    }
    final restoredPreferences = restorePreferences
        ? collection.preferences
        : null;
    final appSettingsSnapshot = restoredPreferences == null
        ? null
        : <String, dynamic>{...snapshot.appSettings, ...restoredPreferences};
    if (mode == BackupRestoreMode.merge) {
      final imported = await importCollection(
        collection,
        appSettingsSnapshot: appSettingsSnapshot,
        expectedLibraryFingerprint: snapshot.libraryFingerprint,
      );
      return BackupRestoreResult(
        mode: mode,
        importedSongCount: imported.songs.length,
        importedSetlistCount: imported.setlists.length,
        preferencesRestored:
            restoredPreferences != null && restoredPreferences.isNotEmpty,
      );
    }
    await _tracked('import', () async {
      await repository.replaceLibrary(
        collection.songs,
        collection.setlists,
        appSettings: appSettingsSnapshot,
        expectedLibraryFingerprint: snapshot.libraryFingerprint,
      );
      if (appSettingsSnapshot != null) settings = appSettingsSnapshot;
      await _afterWrite(songsChanged: true);
    });
    return BackupRestoreResult(
      mode: mode,
      importedSongCount: collection.songs.length,
      importedSetlistCount: collection.setlists.length,
      preferencesRestored:
          restoredPreferences != null && restoredPreferences.isNotEmpty,
    );
  }

  static bool _sameBackupSetlistContent(SetlistDocument a, SetlistDocument b) =>
      a.name == b.name &&
      a.notes == b.notes &&
      a.favorite == b.favorite &&
      jsonEncode([
            for (final entry in a.entries) [entry.songId, entry.overrides],
          ]) ==
          jsonEncode([
            for (final entry in b.entries) [entry.songId, entry.overrides],
          ]);

  Future<List<SongDocument>> importText(String text) =>
      _tracked('import', () async {
        final collection = await importCollection(
          ImportedCollection(await decodeSongTextAsync(text), []),
        );
        return collection.songs;
      });

  Future<ImportedCollection> importDocument(
    PickedDocument file, {
    ImportIntent intent = ImportIntent.any,
  }) => _tracked('import', () async {
    final bytes = file.bytes;
    final ImportedCollection decoded;
    if (looksLikeZip(bytes) || isLibraryPackageFileName(file.name)) {
      decoded = await decodeLibraryPackageAsync(bytes);
    } else {
      if (bytes.length > maxImportBytes) {
        throw const FormatException('file_too_large');
      }
      final name = file.name.toLowerCase();
      // Large files decode on a worker isolate; see [decodeSongTextAsync].
      if (name.endsWith('.lrc') || name.endsWith('.ttml')) {
        decoded = ImportedCollection(await decodePickedSongsAsync(file), []);
      } else {
        final text = await decodeImportedTextAsync(bytes);
        if (looksLikeSetlistXml(text)) {
          decoded = ImportedCollection([], [
            await decodeSetlistReferencesAsync(
              text,
              await repository.listSongs(),
              fileName: file.name,
            ),
          ]);
        } else {
          decoded = ImportedCollection(
            await decodeSongTextAsync(text, fileName: file.name),
            [],
          );
        }
      }
    }
    if ((intent == ImportIntent.songs && decoded.songs.isEmpty) ||
        (intent == ImportIntent.setlists && decoded.setlists.isEmpty)) {
      throw const FormatException('unsupported_file');
    }
    return importCollection(decoded);
  });

  static String _stableId(String seed) => stableImportId(seed);

  /// Imports songs and setlists without ever overwriting local work, and
  /// idempotently: importing the same backup or file again creates nothing new.
  /// A song whose id exists with different content is stored under a stable
  /// derived id; a setlist's id is derived from its identity and content, and
  /// one that already exists is left untouched (the user may have edited it).
  Future<ImportedCollection> importCollection(
    ImportedCollection input, {
    JsonMap? appSettingsSnapshot,
    String? expectedLibraryFingerprint,
  }) => _tracked('import', () async {
    final mapping = <String, String>{};
    final incoming = <SongDocument>[];
    final toWrite = <SongDocument>[];
    // Stored songs are compared a batch at a time: each comparison
    // serializes both documents, which belongs on a worker isolate, while a
    // bounded batch keeps a large restore from holding every stored song.
    const batchSize = 64;
    final verdicts = <ImportedSongVerdict?>[];
    for (var start = 0; start < input.songs.length; start += batchSize) {
      final batch = input.songs.skip(start).take(batchSize).toList();
      final stored = [
        for (final song in batch) await repository.getSong(song.id),
      ];
      final compared = (await compareImportedSongs([
        for (final (index, song) in batch.indexed)
          if (stored[index] case final existing?) (existing, song),
      ])).iterator;
      for (final existing in stored) {
        verdicts.add(
          existing == null ? null : (compared..moveNext()).current,
        );
      }
    }
    for (final (index, song) in input.songs.indexed) {
      final verdict = verdicts[index];
      if (verdict == null) {
        mapping[song.id] = song.id;
        incoming.add(song);
        toWrite.add(song);
      } else if (verdict.same) {
        mapping[song.id] = song.id;
        incoming.add(song);
      } else {
        // An externally edited file gets its own identity; importing never
        // overwrites local work. The identity is derived from the content so
        // a repeated import finds its earlier copy instead of adding another.
        final id = verdict.conflictId!;
        mapping[song.id] = id;
        final copy = SongDocument(
          id: id,
          title: song.title,
          artist: song.artist,
          body: song.body,
          metadata: song.metadata,
          sources: song.sources,
          timingTracks: song.timingTracks,
          selectedRecording: song.selectedRecording,
          activeTimingTrackId: song.activeTimingTrackId,
          favorite: song.favorite,
          createdAt: song.createdAt,
          updatedAt: song.updatedAt,
          revision: song.revision,
          extra: {...song.extra, 'importedFromId': song.id},
          preservedExtensions: song.preservedExtensions,
          extensionError: song.extensionError,
        );
        incoming.add(copy);
        if (await repository.getSong(id) == null) toWrite.add(copy);
      }
    }
    final importedSets = <SetlistDocument>[];
    final newSets = <SetlistDocument>[];
    for (final set in input.setlists) {
      final mapped = [
        for (final entry in set.entries)
          (
            songId: mapping[entry.songId] ?? entry.songId,
            overrides: entry.overrides,
          ),
      ];
      final id = _stableId(
        'setlist:${jsonEncode({
          'id': set.id,
          'name': set.name,
          'notes': set.notes,
          'favorite': set.favorite,
          'entries': [
            for (final e in mapped) [e.songId, e.overrides],
          ],
        })}',
      );
      final document = SetlistDocument(
        id: id,
        name: set.name,
        notes: set.notes,
        favorite: set.favorite,
        createdAt: set.createdAt,
        entries: [
          for (var i = 0; i < mapped.length; i++)
            SetlistEntry(
              id: _stableId('entry:$id:$i'),
              songId: mapped[i].songId,
              overrides: mapped[i].overrides,
            ),
        ],
      );
      importedSets.add(document);
      if (await repository.getSetlist(id) == null) newSets.add(document);
    }
    if (toWrite.isNotEmpty ||
        newSets.isNotEmpty ||
        appSettingsSnapshot != null) {
      await repository.importCollection(
        toWrite,
        newSets,
        appSettings: appSettingsSnapshot,
        expectedLibraryFingerprint: expectedLibraryFingerprint,
      );
      if (appSettingsSnapshot != null) settings = appSettingsSnapshot;
      if (toWrite.isNotEmpty || newSets.isNotEmpty) {
        await _afterWrite(songsChanged: toWrite.isNotEmpty);
      } else {
        _emit();
      }
    }
    return ImportedCollection(incoming, importedSets);
  });

  @override
  void dispose() {
    cancelOpenOpusWork();
    _disposed = true;
    _discoveryTraceNotification?.cancel();
    preferredArrangementPreparer.clear();
    _sealDiscoveryStage(_discoveryStage);
    combineRunner.discard();
    _historicalCacheUses = const [];
    _autoSyncTimer?.cancel();
    _reloadRetry?.cancel();
    for (final service in {..._syncProviders.values, ?_sync}) {
      service.cancel();
    }
    _cancelCatalogSearch();
    _cancelArtworkLookups();
    _discoveryCancel?.cancel();
    // Close the HTTP client only once the cancelled sync has stopped, so its
    // workers do not spend retries on a closed client.
    final closing = {..._syncProviders.values, ?_sync};
    if (closing.isNotEmpty) {
      unawaited(
        (_activeSyncAction ?? Future<void>.value())
            .catchError((Object _) {})
            .then<void>((_) {
              for (final service in closing) {
                service.close();
              }
            }),
      );
    }
    final transport = _ownedTransport;
    if (transport != null) {
      unawaited(
        transport.close().then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            FlutterError.reportError(
              FlutterErrorDetails(
                exception: error,
                stack: stack,
                library: 'singbook',
                context: ErrorDescription(
                  'while closing the app controller provider transport',
                ),
              ),
            );
          },
        ),
      );
    }
    if (_ownsRepository && _repository != null) {
      // Let in-flight background database work finish before closing a
      // repository owned by this controller.
      final owned = _repository!;
      unawaited(
        Future.wait<void>([
          _recentQueue,
          _chartWriteTail,
          if (_activeSyncAction != null)
            _activeSyncAction!.then<void>((_) {}, onError: (Object _) {}),
          for (final completion in _closingDiscoveryStages.values)
            completion.then<void>((_) {}, onError: (Object _) {}),
        ]).then<void>((_) => owned.close()).catchError((Object _) {}),
      );
    }
    messages.dispose();
    super.dispose();
  }
}

enum _ChartTargetKind { reference, name }

typedef _ChartTargetSeed = ({
  List<String> references,
  (String, String) display,
  (String, String)? reference,
});

// Transfer only identity fields so indexing never copies chart or source bodies.
_ChartTargetSeed? _chartTargetSeed(SongDocument song) {
  if (song.extra['syncConflict'] != null) return null;
  final reference = song.selectedRecording;
  return (
    references: librarySongReferenceKeys(song).toList(),
    display: (song.title, song.artist),
    reference: reference == null ? null : (reference.title, reference.artist),
  );
}

Iterable<(_ChartTargetKind, String)> _chartTargetKeysForSeed(
  _ChartTargetSeed? seed,
) sync* {
  if (seed == null) return;
  for (final key in seed.references) {
    yield (_ChartTargetKind.reference, key);
  }
  for (final key in librarySongNames(seed.display, seed.reference)) {
    yield (_ChartTargetKind.name, key);
  }
}

Future<Map<(_ChartTargetKind, String), Set<int>>> _prepareChartTargetBuckets(
  List<_ChartTargetSeed?> seeds,
) => Isolate.run(() {
  final buckets = <(_ChartTargetKind, String), Set<int>>{};
  for (var index = 0; index < seeds.length; index++) {
    for (final key in _chartTargetKeysForSeed(seeds[index])) {
      (buckets[key] ??= {}).add(index);
    }
  }
  return buckets;
}, debugName: 'singbook-library-chart-index');

/// Batches newly accepted provider evidence independently of the preview and
/// UI. A closed discovery keeps already accepted data and ignores later input.
class _DiscoveryStage {
  _DiscoveryStage(
    this.repository,
    this.identity,
    this.generation, {
    Future<void>? after,
  }) : _tail =
           after?.then<void>((_) {}, onError: (Object _) {}) ??
           Future<void>.value() {
    started = _append(
      () => repository.beginDiscoverySession(
        candidateIdentity: identity,
        generation: generation,
      ),
    );
  }

  final LibraryRepository repository;
  final String identity;
  final int generation;
  late final Future<void> started;
  var _batch = <SourceResult>[];
  Future<void> _tail;
  ({Object error, StackTrace stack})? _writeFailure;
  final _sourceWriteFailures = <String, ({Object error, StackTrace stack})>{};
  bool _batchQueued = false;
  bool _sealed = false;

  final _diagnostics = Expando<Future<String?>>();

  void prepareDiagnostics(SongDocument document) {
    _diagnostics[document] ??= repository
        .stageMergeDiagnostics(
          document,
          candidateIdentity: identity,
          generation: generation,
        )
        .then<String?>((hash) => hash, onError: (Object _) => null);
  }

  Future<String?>? diagnosticsFor(SongDocument? document) =>
      document == null ? null : _diagnostics[document];

  Future<void> get pending => pendingFor();

  Future<void> pendingFor({String? sourceId}) {
    final completion = _tail.then((_) {
      // An explicit lightweight Save can recover a durably staged version
      // when a different source failed. A combined Save needs all its inputs.
      final failure =
          _writeFailure ??
          (sourceId == null
              ? _sourceWriteFailures.values.firstOrNull
              : _sourceWriteFailures[sourceId]);
      if (failure != null) {
        Error.throwWithStackTrace(failure.error, failure.stack);
      }
    });
    // Save may capture this barrier while it waits for its own write turn.
    unawaited(completion.then<void>((_) {}, onError: (Object _) {}));
    return completion;
  }

  Future<void> _append(Future<void> Function() write) {
    final attempt = _tail.then((_) => write());
    // Report incomplete evidence through pending, but allow later batches
    // and session sealing to proceed after a failed transaction.
    _tail = attempt.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        _writeFailure ??= (error: error, stack: stack);
      },
    );
    return attempt;
  }

  void add(Iterable<SourceResult> sources) {
    if (_sealed) return;
    // A provider can replace an accepted payload while a write is queued.
    // Keep both observations in order. The repository deduplicates content.
    _batch.addAll(sources);
    if (_batchQueued) return;
    _batchQueued = true;
    _append(() async {
      _batchQueued = false;
      final inputs = _batch;
      _batch = [];
      await started;
      try {
        await repository.stageDiscoverySources(
          candidateIdentity: identity,
          generation: generation,
          sources: inputs,
        );
      } catch (error, stack) {
        // The staging transaction is atomic, so each input in the failed
        // batch may be missing from history even if later batches succeed.
        for (final source in inputs) {
          _sourceWriteFailures[source.id] ??= (error: error, stack: stack);
        }
      }
    });
  }

  Future<void>? seal() {
    if (_sealed) return null;
    _sealed = true;
    return _append(() async {
      await started;
      await repository.sealDiscoverySession(
        candidateIdentity: identity,
        generation: generation,
      );
    });
  }
}
