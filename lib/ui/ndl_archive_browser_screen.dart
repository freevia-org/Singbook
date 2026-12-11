import 'package:flutter/material.dart';

import '../application/ndl_archive_browser.dart';
import '../providers/extra/ndl_historical_dataset.dart';

/// Localized copy supplied by the host of the standalone archive browser.
class NdlArchiveBrowserLabels {
  const NdlArchiveBrowserLabels({
    required this.title,
    required this.metadataNotice,
    required this.titleQuery,
    required this.search,
    required this.loading,
    required this.loadError,
    required this.retry,
    required this.queryTooLong,
    required this.noMatches,
    required this.resultCount,
    required this.snapshot,
    required this.documentation,
    required this.contributors,
    required this.publisher,
    required this.publicationDate,
    required this.productNumber,
    required this.genre,
    required this.historicalAccess,
    required this.historicalCopyright,
    required this.openArchiveItem,
  });

  final String title;

  /// Explains that the public-domain statement covers bibliographic metadata
  /// only and that historical statements grant no current access or reuse.
  final String metadataNotice;
  final String titleQuery, search, loading, loadError, retry, queryTooLong;
  final String noMatches;
  final String Function(int count) resultCount;
  final String Function(String snapshotId) snapshot;
  final String documentation, contributors, publisher, publicationDate;
  final String productNumber, genre, historicalAccess, historicalCopyright;
  final String Function(String pid) openArchiveItem;
}

/// Isolated title search for a pinned NDL bibliographic snapshot.
class NdlArchiveBrowserScreen extends StatefulWidget {
  const NdlArchiveBrowserScreen({
    super.key,
    required this.browser,
    required this.labels,
    required this.onOpenLink,
  });

  final NdlArchiveTitleBrowser browser;
  final NdlArchiveBrowserLabels labels;

  /// Invoked only by activating a documentation or archive-item button.
  final ValueChanged<Uri> onOpenLink;

  @override
  State<NdlArchiveBrowserScreen> createState() =>
      _NdlArchiveBrowserScreenState();
}

enum _SearchState { idle, loading, error, queryTooLong, complete }

class _NdlArchiveBrowserScreenState extends State<NdlArchiveBrowserScreen> {
  final _query = TextEditingController();
  var _state = _SearchState.idle;
  var _generation = 0;
  List<NdlHistoricalItem> _items = const [];

  // Mirrors the browser's accepted UTF-16 query length.
  static const _maxQueryLength = 256;

  @override
  void didUpdateWidget(covariant NdlArchiveBrowserScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.browser, oldWidget.browser)) {
      _generation++;
      _state = _SearchState.idle;
      _items = const [];
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _editQuery(String _) {
    _generation++;
    if (_state == _SearchState.idle) return;
    setState(() {
      _state = _SearchState.idle;
      _items = const [];
    });
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty || _state == _SearchState.loading) return;
    if (query.length > _maxQueryLength) {
      setState(() => _state = _SearchState.queryTooLong);
      return;
    }

    FocusScope.of(context).unfocus();
    final generation = ++_generation;
    setState(() {
      _state = _SearchState.loading;
      _items = const [];
    });

    try {
      final items = await widget.browser.searchTitle(query);
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = items;
        _state = _SearchState.complete;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() => _state = _SearchState.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final labels = widget.labels;
    return Scaffold(
      appBar: AppBar(title: Text(labels.title)),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: _items.length + 1,
          itemBuilder: (context, index) {
            if (index > 0) {
              final item = _items[index - 1];
              return _ArchiveItemCard(
                key: ValueKey(item.pid),
                item: item,
                labels: labels,
                onOpen: () => widget.onOpenLink(item.archivePage),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.browser.attribution),
                Text(labels.snapshot(widget.browser.snapshotId)),
                const SizedBox(height: 8),
                Text(labels.metadataNotice),
                TextButton(
                  onPressed: () =>
                      widget.onOpenLink(widget.browser.documentationPage),
                  child: Text(labels.documentation),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _query,
                  textInputAction: TextInputAction.search,
                  onChanged: _editQuery,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: labels.titleQuery,
                    errorText: _state == _SearchState.queryTooLong
                        ? labels.queryTooLong
                        : null,
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: _state == _SearchState.loading ? null : _search,
                  child: Text(labels.search),
                ),
                const SizedBox(height: 8),
                if (_state == _SearchState.loading)
                  LinearProgressIndicator(semanticsLabel: labels.loading),
                if (_state == _SearchState.error) ...[
                  Semantics(
                    container: true,
                    liveRegion: true,
                    child: Text(labels.loadError),
                  ),
                  OutlinedButton(onPressed: _search, child: Text(labels.retry)),
                ],
                if (_state == _SearchState.complete)
                  Semantics(
                    container: true,
                    liveRegion: true,
                    child: Text(
                      _items.isEmpty
                          ? labels.noMatches
                          : labels.resultCount(_items.length),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ArchiveItemCard extends StatelessWidget {
  const _ArchiveItemCard({
    super.key,
    required this.item,
    required this.labels,
    required this.onOpen,
  });

  final NdlHistoricalItem item;
  final NdlArchiveBrowserLabels labels;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final fields = <(String, String)>[
      if (item.creatorCredits.isNotEmpty)
        (labels.contributors, item.creatorCredits.join('\n')),
      if (item.publisher case final value?) (labels.publisher, value),
      if (item.publicationDate case final value?)
        (labels.publicationDate, value),
      if (item.productNumber case final value?) (labels.productNumber, value),
      if (item.genre case final value?) (labels.genre, value),
      if (item.accessRestriction case final value?)
        (labels.historicalAccess, value),
      if (item.copyrightStatus case final value?)
        (labels.historicalCopyright, value),
    ];
    final theme = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(item.title, style: theme.titleMedium),
            ),
            SelectableText(item.pid),
            for (final (label, value) in fields) ...[
              const SizedBox(height: 8),
              Text(label, style: theme.labelLarge),
              Text(value),
            ],
            TextButton(
              onPressed: onOpen,
              child: Text(labels.openArchiveItem(item.pid)),
            ),
          ],
        ),
      ),
    );
  }
}
