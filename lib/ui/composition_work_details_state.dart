import 'package:flutter/foundation.dart';

/// Data for a read-only composition view. It deliberately contains no
/// recording, performer, lyric, artwork or save fields.
@immutable
class CompositionWorkDetails {
  const CompositionWorkDetails({
    required this.title,
    required this.composer,
    required this.source,
    required this.attribution,
    this.subtitle,
  });

  final String title;
  final String composer;
  final String source;
  final String attribution;
  final String? subtitle;
}

/// Loading and failure do not expose stale or partially resolved work data.
@immutable
class CompositionWorkDetailsState {
  const CompositionWorkDetailsState.loading()
    : details = null,
      isLoading = true;
  const CompositionWorkDetailsState.unavailable()
    : details = null,
      isLoading = false;
  const CompositionWorkDetailsState.ready(CompositionWorkDetails this.details)
    : isLoading = false;

  final CompositionWorkDetails? details;
  final bool isLoading;
}
