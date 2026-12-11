import 'package:flutter/material.dart';

import '../l10n/generated/app_localizations.dart';
import 'composition_work_details_state.dart';

/// Read-only composition details. Routing, networking and persistence are
/// intentionally left to the caller; this widget does not expose Save.
class CompositionWorkDetailsView extends StatelessWidget {
  const CompositionWorkDetailsView({super.key, required this.state});
  final CompositionWorkDetailsState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final details = state.details;
    if (state.isLoading) {
      return Center(child: Text(l10n.searchLoading));
    }
    if (details == null) {
      return Center(child: Text(l10n.searchError));
    }
    return SingleChildScrollView(
      key: const ValueKey('composition-work-details'),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.providerDescCompositionMetadataOnly),
          const SizedBox(height: 12),
          SelectableText(
            details.title,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (details.subtitle?.trim().isNotEmpty == true) ...[
            const SizedBox(height: 8),
            SelectableText(details.subtitle!),
          ],
          const SizedBox(height: 16),
          Text(
            l10n.editorComposerField,
            style: Theme.of(context).textTheme.labelMedium,
          ),
          SelectableText(details.composer),
          const SizedBox(height: 16),
          Text(
            l10n.searchSourceLabel,
            style: Theme.of(context).textTheme.labelMedium,
          ),
          SelectableText(details.source),
          if (details.attribution.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            SelectableText(details.attribution),
          ],
        ],
      ),
    );
  }
}
