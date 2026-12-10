import 'dart:convert';
import 'dart:typed_data';

/// One archival item in the NDL Historical Recordings bibliographic snapshot.
/// The PID identifies this archive item. The product number, title and creator
/// text can aid discovery but supply no cross-catalog recording identity.
class NdlHistoricalItem {
  const NdlHistoricalItem._({
    required this.pid,
    required this.title,
    required this.creatorCredits,
    required this.publisher,
    required this.publicationDate,
    required this.productNumber,
    required this.genre,
    required this.accessRestriction,
    required this.copyrightStatus,
  });

  final String pid;

  /// The original title field, including separators between title variants.
  final String title;

  /// As supplied by NDL, including Japanese role labels. No role is inferred
  /// from an unstructured creator string.
  final List<String> creatorCredits;
  final String? publisher, publicationDate, productNumber, genre;

  /// Historical source statements about the item. These grant no current
  /// access or reuse permission.
  final String? accessRestriction, copyrightStatus;

  Uri get archivePage => Uri.https(
    'dl.ndl.go.jp',
    '/pid/${pid.substring('info:ndljp/pid/'.length)}',
  );
}

/// Offline reader for the February 2, 2026 NDL online-access TSV schema.
/// NDL provides the bibliographic metadata as public domain. That statement
/// applies to the dataset metadata only.
class NdlHistoricalDataset {
  NdlHistoricalDataset._(Map<String, NdlHistoricalItem> items)
    : _items = Map.unmodifiable(items);

  static const attribution =
      'National Diet Library, Historical Recordings Collection';
  static const documentationUrl =
      'https://www.ndl.go.jp/en/dlib/standards/opendataset/';
  static const maxTsvBytes = 4 * 1024 * 1024;
  static const maxRows = 10000;
  static const maxResults = 50;
  static const _header =
      '永続的識別子\tタイトル\t著者\t出版者\t出版日（W3CDTF）\t商品番号\t歴史的音源ジャンル\t公開範囲\t権利区分';
  static final _pid = RegExp(r'^info:ndljp/pid/[1-9][0-9]{0,15}$');
  static final _invalidField = RegExp(r'[\x00-\x1f\x7f-\x9f\ufeff]');
  static final _searchWhitespace = RegExp(r'[\s\u3000]+');
  static final _fullwidthAscii = RegExp(r'[\uFF01-\uFF5E]');

  final Map<String, NdlHistoricalItem> _items;

  int get length => _items.length;

  /// Reads already-extracted UTF-8 bytes. Rejects header-only input, malformed
  /// rows and duplicate PIDs. A truncated file can end on a valid row.
  /// Delivery must verify a pinned artifact hash and expected row count to
  /// establish snapshot completeness.
  factory NdlHistoricalDataset.fromTsv(Uint8List bytes) {
    if (bytes.length > maxTsvBytes) {
      throw const FormatException('NDL TSV exceeds byte limit');
    }

    final lines = const LineSplitter().convert(utf8.decode(bytes));
    if (lines.isEmpty || lines.first != _header) {
      throw const FormatException('Unexpected NDL TSV header');
    }
    if (lines.length == 1) {
      throw const FormatException('NDL TSV has no data rows');
    }
    if (lines.length - 1 > maxRows) {
      throw const FormatException('NDL TSV exceeds row limit');
    }

    final items = <String, NdlHistoricalItem>{};
    for (var index = 1; index < lines.length; index++) {
      final fields = lines[index].split('\t');
      if (fields.length != 9 ||
          fields.any(
            (field) => field.length > 4096 || _invalidField.hasMatch(field),
          ) ||
          !_pid.hasMatch(fields[0]) ||
          !fields[1].split('||').any((title) => title.trim().isNotEmpty)) {
        throw FormatException('Invalid NDL TSV row ${index + 1}');
      }

      final pid = fields[0];
      if (items.containsKey(pid)) {
        throw FormatException('Duplicate NDL PID at row ${index + 1}');
      }
      items[pid] = NdlHistoricalItem._(
        pid: pid,
        title: fields[1],
        creatorCredits: List.unmodifiable(
          fields[2].split('||').where((credit) => credit.trim().isNotEmpty),
        ),
        publisher: _nonempty(fields[3]),
        publicationDate: _nonempty(fields[4]),
        productNumber: _nonempty(fields[5]),
        genre: _nonempty(fields[6]),
        accessRestriction: _nonempty(fields[7]),
        copyrightStatus: _nonempty(fields[8]),
      );
    }
    return NdlHistoricalDataset._(items);
  }

  NdlHistoricalItem? lookupPid(String pid) => _items[pid];

  /// Literal title discovery with case, whitespace, and fullwidth ASCII
  /// normalization on each title variant. Exact variant matches precede
  /// substring matches, each group in source order. Each archive item appears
  /// at most once.
  List<NdlHistoricalItem> searchTitle(String title, {int limit = maxResults}) {
    if (title.length > 256 || limit <= 0) return const [];
    final query = _searchKey(title);
    if (query.isEmpty) return const [];

    final cap = limit.clamp(1, maxResults);
    final exact = <NdlHistoricalItem>[];
    final partial = <NdlHistoricalItem>[];
    for (final item in _items.values) {
      final variants = item.title.split('||').map(_searchKey).toList();
      if (variants.contains(query)) {
        exact.add(item);
        if (exact.length == cap) break;
      } else if (partial.length < cap &&
          variants.any((variant) => variant.contains(query))) {
        partial.add(item);
      }
    }
    return List.unmodifiable([...exact, ...partial.take(cap - exact.length)]);
  }

  static String? _nonempty(String value) => value.trim().isEmpty ? null : value;

  static String _searchKey(String value) => value
      .replaceAllMapped(
        _fullwidthAscii,
        (match) => String.fromCharCode(match[0]!.codeUnitAt(0) - 0xFEE0),
      )
      .toLowerCase()
      .replaceAll(_searchWhitespace, ' ')
      .trim();
}
