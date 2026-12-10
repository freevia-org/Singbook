import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/providers/extra/ndl_historical_dataset.dart';

const _header =
    '永続的識別子\tタイトル\t著者\t出版者\t出版日（W3CDTF）\t商品番号\t歴史的音源ジャンル\t公開範囲\t権利区分';

const _first =
    'info:ndljp/pid/1001\t星の架空曲\t架空甲[作詞]||架空乙[作曲]||架空乙[歌]\t'
    '架空レーベル\t\tABC-42\t架空分類\tインターネット公開\t許諾';
const _second =
    'info:ndljp/pid/1002\t星の架空曲\t架空丙\t架空レーベル\t1927\tABC-42\t'
    '架空分類\tインターネット公開\t保護期間満了';

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

NdlHistoricalDataset _dataset(Iterable<String> rows) =>
    NdlHistoricalDataset.fromTsv(
      _bytes('\ufeff$_header\r\n${rows.join('\r\n')}\r\n'),
    );

void main() {
  test('preserves independent archive PIDs and scoped raw facts', () {
    final dataset = _dataset([_first, _second]);
    final matches = dataset.searchTitle('星の架空曲');
    expect(dataset.length, 2);
    expect(matches.map((item) => item.pid), [
      'info:ndljp/pid/1001',
      'info:ndljp/pid/1002',
    ]);
    final first = matches.first;
    final second = matches.last;
    expect(dataset.lookupPid(first.pid), same(first));
    expect(dataset.lookupPid('ABC-42'), isNull);
    expect(first.archivePage.toString(), 'https://dl.ndl.go.jp/pid/1001');
    expect(first.creatorCredits, ['架空甲[作詞]', '架空乙[作曲]', '架空乙[歌]']);
    expect(second.creatorCredits, ['架空丙']);
    expect(first.publicationDate, isNull);
    expect(second.publicationDate, '1927');
    expect(first.productNumber, second.productNumber);
    expect(first.publisher, '架空レーベル');
    expect(first.genre, '架空分類');
    expect(first.accessRestriction, 'インターネット公開');
    expect(first.copyrightStatus, '許諾');
    expect(second.copyrightStatus, '保護期間満了');
    expect(() => first.creatorCredits.clear(), throwsUnsupportedError);
    expect(() => matches.clear(), throwsUnsupportedError);
  });

  test('title discovery ranks exact matches and bounds the result count', () {
    final dataset = _dataset([
      _first.replaceFirst('星の架空曲', '序曲 星の架空曲'),
      _second,
      for (var pid = 1003; pid < 1063; pid++)
        _second.replaceFirst('/1002', '/$pid'),
    ]);
    expect(
      dataset.searchTitle('　星の架空曲 ', limit: 1).single.pid,
      'info:ndljp/pid/1002',
    );
    expect(dataset.searchTitle('架空曲').first.pid, 'info:ndljp/pid/1001');
    expect(dataset.searchTitle('架空曲', limit: 500), hasLength(50));
    expect(dataset.searchTitle('架空曲', limit: 0), isEmpty);
    expect(dataset.searchTitle(' '), isEmpty);
    expect(dataset.searchTitle('x' * 257), isEmpty);
    expect(dataset.searchTitle('架空丙'), isEmpty);
  });

  test('matches title variants independently and preserves the raw title', () {
    const rawTitle = '別の架空曲|| 星の架空曲 ||序曲 星の架空曲';
    final dataset = _dataset([
      _first.replaceFirst('星の架空曲', '序曲 星の架空曲'),
      _second.replaceFirst('星の架空曲', rawTitle),
    ]);

    final matches = dataset.searchTitle('星の架空曲');
    expect(matches.map((item) => item.pid), [
      'info:ndljp/pid/1002',
      'info:ndljp/pid/1001',
    ]);
    expect(matches.first.title, rawTitle);
    expect(dataset.searchTitle('別の架空曲').single, same(matches.first));
    expect(dataset.searchTitle('別の架空曲|| 星の架空曲'), isEmpty);
    expect(dataset.searchTitle('架空曲 星の架空曲'), isEmpty);
  });

  test('folds fullwidth ASCII within individual title variants', () {
    const rawTitle = '前奏　ＡｂＣ－１２|| Finale 3！';
    final dataset = _dataset([
      _first.replaceFirst('星の架空曲', '序曲 前奏 ABC-12'),
      _second.replaceFirst('星の架空曲', rawTitle),
    ]);
    final match = dataset.searchTitle('前奏 abc-12', limit: 1).single;
    expect(match.pid, 'info:ndljp/pid/1002');
    expect(match.title, rawTitle);
    expect(dataset.searchTitle('ＦＩＮＡＬＥ　３!').single, same(match));
    expect(dataset.searchTitle('１２||Ｆｉｎａｌｅ'), isEmpty);
    expect(dataset.searchTitle('１２｜｜Ｆｉｎａｌｅ'), isEmpty);
    expect(dataset.searchTitle('Ａ' * 257), isEmpty);
    expect(dataset.searchTitle('ＦＩＮＡＬＥ', limit: 0), isEmpty);
  });

  test('rejects invalid encoding, headers, rows and repeated PIDs', () {
    expect(
      () => NdlHistoricalDataset.fromTsv(Uint8List.fromList([0xff])),
      throwsFormatException,
    );
    expect(
      () => NdlHistoricalDataset.fromTsv(
        _bytes(_header.replaceFirst('著者', '作者')),
      ),
      throwsFormatException,
    );
    expect(
      () => NdlHistoricalDataset.fromTsv(_bytes('$_header\r\n')),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'NDL TSV has no data rows',
        ),
      ),
    );
    for (final row in [
      _first.replaceFirst('info:ndljp/pid/1001', 'https://example.test/1001'),
      _first.replaceFirst('星の架空曲', ''),
      _first.replaceFirst('星の架空曲', ' || '),
      _first.replaceFirst('星の架空曲', '\u0000'),
      _first.replaceFirst('星の架空曲', 'x' * 4097),
      '$_first\textra',
    ]) {
      expect(() => _dataset([_second, row]), throwsFormatException);
    }
    expect(() => _dataset([_first, _first]), throwsFormatException);
  });

  test('rejects byte and row limit excess', () {
    expect(
      () => NdlHistoricalDataset.fromTsv(
        Uint8List(NdlHistoricalDataset.maxTsvBytes + 1),
      ),
      throwsFormatException,
    );
    expect(
      () => _dataset(List.filled(NdlHistoricalDataset.maxRows + 1, _first)),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'NDL TSV exceeds row limit',
        ),
      ),
    );
  });
}
