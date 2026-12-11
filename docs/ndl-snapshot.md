# NDL Historical Recordings metadata snapshot

Attribution belongs to the National Diet Library, Historical Recordings
Collection. The February 2, 2026 snapshot covers the online-access
bibliographic dataset. NDL's public-domain terms apply to the bibliographic
metadata. The item-level `access` and `rights` strings describe historical
source statements. Consult the current archive page for item-specific access
and reuse terms. [NDL open datasets](https://www.ndl.go.jp/en/dlib/standards/opendataset/)

## Build and verify

Run the generator with Python 3.10 or later and the exact local, uncompressed
TSV. The input may include a UTF-8 BOM, which is covered by the byte digest.

| Source pin | Expected value |
| --- | --- |
| Snapshot date | `2026-02-02` |
| TSV bytes | `1494219` |
| TSV data rows | `6137` |
| TSV SHA-256 | `ed695706a2c389b0ef60668f17d73a03446c632f0cbaba3310a4173a4bba987e` |
| Source ZIP SHA-256 | `59316685ef80ae3d50f24c1d7a486a12422aed2edc286677bee6500b413b8e6a` |

```text
python tool/ndl/build_snapshot.py /path/to/metadata.tsv /path/to/ndl-snapshot.json
python tool/ndl/build_snapshot.py /path/to/metadata.tsv /path/to/ndl-snapshot.json --check
python -B -m unittest discover -s test/scripts -p ndl_snapshot_test.py
```

Use `-` for a binary stdin stream of the extracted TSV or binary stdout for
the JSON projection. `--check` requires an existing output file and compares
its exact bytes. Both modes print the projected byte count and SHA-256 to
stderr. The ZIP digest records upstream provenance. The generator verifies
the uncompressed TSV by byte count and SHA-256 before decoding it, then
validates its header, fields, distinct PIDs and data-row count before writing.

## Output contract

Schema version 1 is compact UTF-8 JSON with a single trailing line feed. The
envelope contains `schemaVersion`, `source` and `records`. `source` records
the dataset name, attribution, documentation URL, license scope, snapshot
date, both pinned digests, the input byte count and the record count.

Records are sorted numerically by the identifier suffix. Each record contains
exactly nine string fields in the following order. Empty fields remain empty
strings. Title variants and creator role labels stay verbatim, including `||`
separators. The PID identifies an archive item. Title, creator and product
number are descriptive metadata and do not establish matching recording identity.

| Field | NDL column |
| --- | --- |
| `pid` | 永続的識別子 |
| `title` | タイトル |
| `creator` | 著者 |
| `publisher` | 出版者 |
| `publicationDate` | 出版日（W3CDTF） |
| `productNumber` | 商品番号 |
| `genre` | 歴史的音源ジャンル |
| `access` | 公開範囲 |
| `rights` | 権利区分 |

The projection contains the nine allowlisted metadata columns and the
provenance envelope. The build tool has no network operations. Source ZIP,
raw TSV and item media are outside the projection.

The verified projection of this pin is 2,206,496 bytes. Its SHA-256 is
`ff9eedce3eac55bbad7a2ce0adc68f00b67e0501f17d0f489637f548acb7ffea`.
