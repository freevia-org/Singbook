import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/generated/app_localizations.dart';
import 'format.dart';
import 'library/collation.dart' show foldForSearch;
import 'localized_labels.dart';
import 'song_search.dart';
import 'verse_ui_state.dart';

/// Menu, dialog and sheet flows shared by the song, setlist and reader
/// screens. They talk to the UI controller only; outcomes are reported through
/// [VerseUiController.notices].

/// Saved items expose the same actions wherever they appear. Reader-only
/// controls and setlist-entry actions can extend these shared sets.
const songLibraryActions = <String>{
  'edit',
  'info',
  'add',
  'share',
  'share_credits_zip',
  'share_pdf',
  'copy',
  'print',
  'delete',
};
const setlistLibraryActions = <String>{
  'edit',
  'duplicate',
  'share',
  'share_pdf',
  'copy',
  'print',
  'delete',
};

/// One action order for library rows, Recent, readers and editors. Screens
/// supply only their available actions; filtering never changes the order.
List<PopupMenuEntry<String>> buildLibraryActionMenu(
  AppLocalizations l10n, {
  required Set<String> actions,
  bool isSetlist = false,
  bool timedLyricsChecked = false,
}) {
  final desktopExport =
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;
  final labels = {
    'edit': l10n.actionEdit,
    'info': l10n.songInfo,
    'compare': l10n.searchCompare,
    'timed-lyrics': l10n.playerTimedLyrics,
    'add': l10n.songAddToSetlist,
    'duplicate': l10n.actionDuplicate,
    'override': l10n.setlistEntryOverride,
    'share': desktopExport
        ? '${l10n.actionExport} · ${isSetlist ? '.osts' : 'ChordPro'}'
        : isSetlist
        ? l10n.setlistShare
        : l10n.settingsShareSong,
    'share_credits_zip': l10n.shareCreditsZipAction,
    'share_pdf': desktopExport
        ? '${l10n.actionExport} · PDF'
        : isSetlist
        ? l10n.setlistSharePdf
        : l10n.settingsSharePdf,
    'copy': l10n.actionCopy,
    'print': l10n.actionPrint,
    'delete': l10n.actionDelete,
  };
  const groups = [
    ['edit', 'info', 'compare', 'timed-lyrics', 'add', 'duplicate', 'override'],
    ['share', 'share_credits_zip', 'share_pdf', 'copy', 'print'],
    ['delete'],
  ];
  final entries = <PopupMenuEntry<String>>[];
  for (final group in groups) {
    final visible = group
        .where(
          (action) =>
              actions.contains(action) &&
              (action != 'share_credits_zip' || _creditsLocaleSupported(l10n)),
        )
        .toList();
    if (visible.isEmpty) continue;
    if (entries.isNotEmpty) entries.add(const PopupMenuDivider());
    for (final action in visible) {
      entries.add(
        action == 'timed-lyrics'
            ? CheckedPopupMenuItem<String>(
                value: action,
                checked: timedLyricsChecked,
                child: Text(labels[action]!),
              )
            : PopupMenuItem<String>(
                value: action,
                child: Text(labels[action]!),
              ),
      );
    }
  }
  return entries;
}

Future<void> handleSongMenuAction(
  BuildContext context,
  VerseUiController controller,
  String id,
  String action,
) async {
  switch (action) {
    case 'edit':
      await controller.editSong(id);
    case 'add':
      await showAddSongToSetlist(context, controller, id);
    case 'info':
      await showSongInfo(context, controller, id);
    case 'share':
      await controller.shareSong(id);
    case 'share_credits_zip':
      await confirmShareSongWithCredits(context, controller, id);
    case 'share_pdf':
      await controller.shareSongPdf(id);
    case 'copy':
      await controller.copySongChordPro(id);
    case 'print':
      await controller.printSong(id);
    case 'delete':
      await confirmDeleteSong(context, controller, id);
  }
}

Future<void> handleSetlistAction(
  BuildContext context,
  VerseUiController controller,
  String id,
  String action,
) async {
  switch (action) {
    case 'share':
      await controller.shareSetlist(id);
    case 'share_pdf':
      await controller.shareSetlistPdf(id);
    case 'print':
      await controller.printSetlist(id);
    case 'copy':
      await controller.copySetlist(id);
    case 'duplicate':
      final l10n = AppLocalizations.of(context);
      final name = controller.state.setlists
          .where((item) => item.id == id)
          .map((item) => item.title)
          .firstOrNull;
      await controller.duplicateSetlist(
        id,
        copyName: name == null ? null : l10n.setlistCopyName(name),
      );
    case 'edit':
      await controller.editSetlist(id);
    case 'delete':
      await _confirmDeleteSetlist(context, controller, id);
  }
}

Future<void> _confirmDeleteSetlist(
  BuildContext context,
  VerseUiController controller,
  String id,
) async {
  final l10n = AppLocalizations.of(context);
  final yes = await _confirm(
    context,
    title: l10n.setlistDeleteConfirmTitle,
    message: l10n.setlistDeleteConfirmMessage,
    confirmLabel: l10n.actionDelete,
    cancelLabel: l10n.actionCancel,
  );
  if (yes == true) await controller.deleteSetlist(id);
}

bool _creditsLocaleSupported(AppLocalizations l10n) =>
    const {'en', 'bg', 'uk'}.contains(l10n.localeName.split('_').first);

/// Prepares a snapshot, then confirms disclosure before sharing that ZIP.
Future<void> confirmShareSongWithCredits(
  BuildContext context,
  VerseUiController controller,
  String id,
) async {
  final l10n = AppLocalizations.of(context);
  if (!_creditsLocaleSupported(l10n)) return;
  final disclosureLocale = Localizations.localeOf(context);
  final token = await controller.prepareSongWithCredits(id);
  if (token == null) return;
  if (!context.mounted) {
    controller.discardPreparedCredits(token);
    return;
  }
  if (Localizations.localeOf(context) != disclosureLocale ||
      !_creditsLocaleSupported(AppLocalizations.of(context))) {
    controller.discardPreparedCredits(token);
    return;
  }
  try {
    final yes = await showDialog<bool>(
      context: context,
      builder: (_) => _CreditsConsentDialog(locale: disclosureLocale),
    );
    if (yes == true &&
        context.mounted &&
        Localizations.localeOf(context) == disclosureLocale &&
        _creditsLocaleSupported(AppLocalizations.of(context))) {
      await controller.sharePreparedCredits(token);
    }
  } finally {
    controller.discardPreparedCredits(token);
  }
}

class _CreditsConsentDialog extends StatefulWidget {
  const _CreditsConsentDialog({required this.locale});
  final Locale locale;
  @override
  State<_CreditsConsentDialog> createState() => _CreditsConsentDialogState();
}

class _CreditsConsentDialogState extends State<_CreditsConsentDialog> {
  final _scroll = ScrollController();
  bool _readAll = false;
  bool _localeInvalidated = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_checkEnd);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkEnd());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_localeInvalidated &&
        (Localizations.localeOf(context) != widget.locale ||
            !_creditsLocaleSupported(AppLocalizations.of(context)))) {
      _localeInvalidated = true;
      final route = ModalRoute.of(context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      });
    }
  }

  void _checkEnd() {
    if (!mounted ||
        _readAll ||
        !_scroll.hasClients ||
        !_scroll.position.hasContentDimensions) {
      return;
    }
    if (_scroll.position.extentAfter <= 1) setState(() => _readAll = true);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * .9;
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: NotificationListener<ScrollMetricsNotification>(
                  onNotification: (_) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _checkEnd(),
                    );
                    return false;
                  },
                  child: Semantics(
                    container: true,
                    onScrollUp: () {
                      if (_scroll.hasClients) {
                        final position = _scroll.position;
                        _scroll.animateTo(
                          (position.pixels + position.viewportDimension * .8)
                              .clamp(0, position.maxScrollExtent),
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeOut,
                        );
                      }
                    },
                    onScrollDown: () {
                      if (_scroll.hasClients) {
                        final position = _scroll.position;
                        _scroll.animateTo(
                          (position.pixels - position.viewportDimension * .8)
                              .clamp(0, position.maxScrollExtent),
                          duration: const Duration(milliseconds: 150),
                          curve: Curves.easeOut,
                        );
                      }
                    },
                    child: Scrollbar(
                      controller: _scroll,
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        key: const ValueKey('credits-disclosure-scroll'),
                        controller: _scroll,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.shareCreditsZipAction,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 12),
                            Text(l10n.shareCreditsZipDisclosure),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (!_readAll) ...[
                const SizedBox(height: 8),
                Text(
                  l10n.shareCreditsZipScrollNotice,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 12),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(l10n.actionCancel),
                  ),
                  FilledButton(
                    key: const ValueKey('credits-consent-confirm'),
                    onPressed: _readAll && !_localeInvalidated
                        ? () {
                            if (Localizations.localeOf(context) ==
                                    widget.locale &&
                                _creditsLocaleSupported(
                                  AppLocalizations.of(context),
                                )) {
                              Navigator.pop(context, true);
                            }
                          }
                        : null,
                    child: Text(l10n.shareCreditsZipConfirm),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> confirmDeleteSong(
  BuildContext context,
  VerseUiController controller,
  String id,
) async {
  final l10n = AppLocalizations.of(context);
  final yes = await _confirm(
    context,
    title: l10n.songDeleteConfirmTitle,
    message: l10n.songDeleteConfirmMessage,
    confirmLabel: l10n.actionDelete,
    cancelLabel: l10n.actionCancel,
  );
  if (yes == true) await controller.deleteSong(id);
}

Future<void> confirmClearHistory(
  BuildContext context,
  VerseUiController controller,
) async {
  final l10n = AppLocalizations.of(context);
  final yes = await _confirm(
    context,
    title: l10n.settingsClearHistory,
    message: l10n.settingsClearHistoryConfirm,
    confirmLabel: l10n.actionClear,
    cancelLabel: l10n.actionCancel,
  );
  if (yes == true) controller.clearHistory();
}

/// Asks whether unsaved editor changes may be discarded.
Future<bool> confirmDiscardEdits(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  final yes = await _confirm(
    context,
    title: l10n.editorUnsavedTitle,
    message: l10n.editorUnsavedMessage,
    confirmLabel: l10n.actionDiscard,
    cancelLabel: l10n.editorKeepEditing,
  );
  return yes == true;
}

Future<bool?> _confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  required String cancelLabel,
}) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title),
    content: Text(message),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text(cancelLabel),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: Text(confirmLabel),
      ),
    ],
  ),
);

/// Adds [songId] to a setlist chosen by the person. Without any setlist, one
/// is created (with the localized default name) and the song is added to it.
Future<void> showAddSongToSetlist(
  BuildContext context,
  VerseUiController controller,
  String songId,
) async {
  final l10n = AppLocalizations.of(context);
  final choices = controller.state.setlists;
  if (choices.isEmpty) {
    await controller.createSetlist(name: l10n.setlistCreate, songId: songId);
    return;
  }
  final chosen = await showModalBottomSheet<String>(
    context: context,
    builder: (context) => SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(12),
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              l10n.songAddToSetlist,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          for (final item in choices)
            ListTile(
              title: Text(item.title),
              trailing: const Icon(Icons.add_rounded),
              onTap: () => Navigator.pop(context, item.id),
            ),
        ],
      ),
    ),
  );
  if (chosen != null) await controller.addSongToSetlist(songId, chosen);
}

/// Lets the person pick several songs to append to [setlistId].
Future<void> showAddSongsToSetlist(
  BuildContext context,
  VerseUiController controller,
  String setlistId,
) async {
  final l10n = AppLocalizations.of(context);
  final chosenSongs = await showModalBottomSheet<List<String>>(
    context: context,
    isScrollControlled: true,
    builder: (context) => _SongPickerSheet(
      songs: controller.state.songs,
      title: l10n.setlistAddSongs,
    ),
  );
  if (chosenSongs == null) return;
  for (final songId in chosenSongs) {
    await controller.addSongToSetlist(songId, setlistId);
  }
}

class _SongPickerSheet extends StatefulWidget {
  const _SongPickerSheet({required this.songs, required this.title});
  final List<SongCardData> songs;
  final String title;
  @override
  State<_SongPickerSheet> createState() => _SongPickerSheetState();
}

class _SongPickerSheetState extends State<_SongPickerSheet> {
  final _query = TextEditingController();
  final _selected = <String>{};

  Future<void> _close([List<String>? result]) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (mounted) Navigator.pop(context, result);
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final mediaQuery = MediaQuery.of(context);
    // The same accent-insensitive match as the song lists.
    final needle = foldForSearch(_query.text);
    final songs = widget.songs
        .where((song) => songMatchesQuery(song, needle))
        .toList();
    final availableHeight =
        (mediaQuery.size.height - mediaQuery.viewInsets.bottom).clamp(
          0.0,
          mediaQuery.size.height,
        );
    final height = availableHeight * .9;
    final compact = height < 220;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: mediaQuery.viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: height,
          child: Column(
            children: [
              if (compact)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: l10n.navClose,
                          onPressed: _close,
                          icon: const Icon(Icons.close_rounded),
                        ),
                        Expanded(
                          child: TextField(
                            controller: _query,
                            autofocus:
                                mediaQuery.size.width <= mediaQuery.size.height,
                            textAlignVertical: TextAlignVertical.center,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: l10n.searchHint,
                              prefixIcon: const Icon(Icons.search_rounded),
                              border: const OutlineInputBorder(),
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: l10n.navClose,
                        onPressed: _close,
                        icon: const Icon(Icons.close_rounded),
                      ),
                      Expanded(
                        child: Text(
                          widget.title,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    controller: _query,
                    // Keep a landscape phone's short song list usable; the
                    // search field still opens the keyboard when tapped.
                    autofocus: mediaQuery.size.width <= mediaQuery.size.height,
                    decoration: InputDecoration(
                      hintText: l10n.searchHint,
                      prefixIcon: const Icon(Icons.search_rounded),
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
              Expanded(
                child: songs.isEmpty
                    ? Center(child: Text(l10n.songsEmptySearch))
                    : ListView.builder(
                        itemCount: songs.length,
                        itemBuilder: (context, index) {
                          final song = songs[index];
                          return CheckboxListTile(
                            value: _selected.contains(song.id),
                            visualDensity: compact
                                ? VisualDensity.compact
                                : VisualDensity.standard,
                            title: Text(song.title),
                            subtitle: song.artist.isEmpty
                                ? null
                                : Text(song.artist),
                            controlAffinity: ListTileControlAffinity.leading,
                            onChanged: (checked) => setState(() {
                              if (checked == true) {
                                _selected.add(song.id);
                              } else {
                                _selected.remove(song.id);
                              }
                            }),
                          );
                        },
                      ),
              ),
              Padding(
                padding: EdgeInsets.all(compact ? 6 : 16),
                child: SizedBox(
                  width: double.infinity,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: compact ? 38 : 48,
                      maxHeight: compact ? 44 : 56,
                    ),
                    child: FilledButton.icon(
                      onPressed: _selected.isEmpty
                          ? null
                          : () => _close(_selected.toList(growable: false)),
                      icon: const Icon(Icons.add_rounded),
                      label: Text(
                        '${l10n.setlistAddSongs} (${_selected.length})',
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Edits the key and capo used for one setlist entry. [name] and [notes] are
/// text typed in the setlist form that must be saved together with the change.
Future<void> editEntryOverrides(
  BuildContext context,
  VerseUiController controller,
  String setlistId,
  SetlistEntryData entry, {
  String? name,
  String? notes,
}) async {
  final l10n = AppLocalizations.of(context);
  var key = entry.keyOverride ?? '';
  var capo = entry.capoOverride ?? '';
  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(l10n.setlistEntryOverride),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            initialValue: key,
            decoration: InputDecoration(labelText: l10n.editorKeyField),
            onChanged: (value) => key = value,
          ),
          TextFormField(
            initialValue: capo,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l10n.editorCapoField),
            onChanged: (value) => capo = value,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.actionCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.actionSave),
        ),
      ],
    ),
  );
  if (saved != true) return;
  await controller.saveSetlistEntryOverrides(
    setlistId,
    entry.id,
    key: key,
    capo: capo,
    name: name,
    notes: notes,
  );
}

Future<void> showSongInfo(
  BuildContext context,
  VerseUiController controller,
  String id,
) async {
  final info = await controller.loadSongInfo(id);
  if (!context.mounted || info == null) return;
  final l10n = AppLocalizations.of(context);
  final labels = <(String, String)>[
    ('album', l10n.editorAlbumField),
    ('key', l10n.editorKeyField),
    ('capo', l10n.editorCapoField),
    ('tuning', l10n.editorTuningField),
    ('tempo', l10n.editorTempoField),
    ('timeSignature', l10n.editorTimeSignatureField),
    ('durationSeconds', l10n.editorDurationField),
    ('language', l10n.editorLanguageField),
    ('year', l10n.editorYearField),
    ('composer', l10n.editorComposerField),
    ('lyricist', l10n.editorLyricistField),
    ('copyright', l10n.editorCopyrightField),
    ('license', l10n.editorLicenseField),
  ];
  final fields = <(String, Object?)>[
    for (final label in labels)
      (
        label.$2,
        label.$1 == 'durationSeconds' && info.fields[label.$1] is num
            ? formatDuration((info.fields[label.$1] as num).toDouble())
            : info.fields[label.$1],
      ),
  ].where((entry) => entry.$2 != null && entry.$2.toString().isNotEmpty);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: BoxConstraints(
      maxWidth: 640,
      maxHeight: MediaQuery.sizeOf(context).height * .9,
    ),
    builder: (context) => SafeArea(
      top: false,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.songInfo,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: l10n.navClose,
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          Text(info.title, style: Theme.of(context).textTheme.headlineSmall),
          if (info.artist.isNotEmpty)
            Text(info.artist, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          for (final field in fields)
            ListTile(
              dense: true,
              title: Text(field.$1),
              subtitle: Text('${field.$2}'),
            ),
          if (info.linkedEvidenceOmitted)
            ListTile(
              key: const ValueKey('song-info-evidence-omitted'),
              title: Text(l10n.songInfoEvidenceOmitted),
            ),
          if (info.sources.isNotEmpty) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Text(
                l10n.songInfoSources,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            for (final source in info.sources) ...[
              ListTile(
                dense: true,
                leading: const Icon(Icons.source_outlined),
                title: Text(source.providerName),
                subtitle: Text(
                  [
                    if (source.isCdcat)
                      'CDCat contributors'
                    else
                      source.attribution,
                    if (source.isCdcat && source.cdcatTrackId != null)
                      'CC BY-SA 4.0 — https://creativecommons.org/licenses/by-sa/4.0/',
                    if (source.cdcatMetadataUnverified)
                      l10n.cdcatMetadataUnverified,
                    if (source.matchReason != null &&
                        source.matchReason!.isNotEmpty)
                      localizedMatchReason(l10n, source.matchReason),
                  ].where((part) => part.isNotEmpty).join(' · '),
                ),
                trailing: _httpUri(source.url) == null
                    ? null
                    : const Icon(Icons.open_in_new_rounded),
                onTap: _httpUri(source.url) == null
                    ? null
                    : () => launchUrl(
                        _httpUri(source.url)!,
                        mode: LaunchMode.externalApplication,
                      ),
              ),
              if (source.cdcatTrackId != null &&
                  const {
                    'en',
                    'bg',
                    'uk',
                  }.contains(l10n.localeName.split('_').first)) ...[
                ListTile(
                  dense: true,
                  title: Text('${l10n.cdcatTrack} #${source.cdcatTrackId}'),
                  subtitle: Text(
                    '${l10n.cdcatScope}\n${l10n.cdcatLicense}',
                  ),
                ),
                for (final credit in source.cdcatCredits)
                  ListTile(
                    dense: true,
                    title: Text(switch (credit.role) {
                      'artist' => l10n.cdcatArtist,
                      'vocals' => l10n.cdcatVocals,
                      'composer' => l10n.cdcatComposer,
                      'lyricist' => l10n.cdcatLyricist,
                      'arranger' => l10n.cdcatArranger,
                      _ => '',
                    }),
                    subtitle: Text(credit.name),
                  ),
              ],
            ],
          ],
        ],
      ),
    ),
  );
}

Uri? _httpUri(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      !{'http', 'https'}.contains(uri.scheme.toLowerCase())) {
    return null;
  }
  return uri;
}
