"""Build or verify the pinned National Diet Library metadata projection."""

import argparse
import csv
import hashlib
import io
import json
import re
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Snapshot:
    tsv_sha256: str
    tsv_bytes: int
    record_count: int


PIN = Snapshot(
    tsv_sha256="ed695706a2c389b0ef60668f17d73a03446c632f0cbaba3310a4173a4bba987e",
    tsv_bytes=1494219,
    record_count=6137,
)
ZIP_SHA256 = "59316685ef80ae3d50f24c1d7a486a12422aed2edc286677bee6500b413b8e6a"

COLUMNS = {
    "永続的識別子": "pid",
    "タイトル": "title",
    "著者": "creator",
    "出版者": "publisher",
    "出版日（W3CDTF）": "publicationDate",
    "商品番号": "productNumber",
    "歴史的音源ジャンル": "genre",
    "公開範囲": "access",
    "権利区分": "rights",
}
PID = re.compile(r"info:ndljp/pid/([1-9][0-9]{0,15})")
MAX_FIELD_CODE_UNITS = 4096
INVALID_FIELD = re.compile(r"[\x00-\x1f\x7f-\x9f\ufeff]")


def build_snapshot(raw_tsv: bytes, pin: Snapshot = PIN) -> bytes:
    """Verify the entire input before decoding any rows or producing output."""
    if len(raw_tsv) != pin.tsv_bytes:
        raise ValueError(f"Expected a {pin.tsv_bytes}-byte TSV")
    if hashlib.sha256(raw_tsv).hexdigest() != pin.tsv_sha256:
        raise ValueError("TSV SHA-256 does not match the pinned snapshot")

    with io.StringIO(raw_tsv.decode("utf-8-sig"), newline="") as stream:
        rows = csv.reader(stream, delimiter="\t", quoting=csv.QUOTE_NONE, strict=True)
        if next(rows, []) != list(COLUMNS):
            raise ValueError("TSV header does not match the pinned column schema")
        records = {}
        for row in rows:
            if len(row) != len(COLUMNS):
                raise ValueError(f"Unexpected column count on TSV line {rows.line_num}")
            if any(
                len(field.encode("utf-16-le")) > MAX_FIELD_CODE_UNITS * 2
                or INVALID_FIELD.search(field)
                for field in row
            ):
                raise ValueError(f"Invalid field on TSV line {rows.line_num}")
            record = dict(zip(COLUMNS.values(), row))
            if not any(title.strip() for title in record["title"].split("||")):
                raise ValueError(f"Missing title on TSV line {rows.line_num}")
            match = PID.fullmatch(record["pid"])
            if match is None:
                raise ValueError(f"Invalid persistent identifier on TSV line {rows.line_num}")
            number = int(match[1])
            if number in records:
                raise ValueError(f"Duplicate persistent identifier on TSV line {rows.line_num}")
            records[number] = record

    if len(records) != pin.record_count:
        raise ValueError(f"Expected {pin.record_count} records, found {len(records)}")

    result = {
        "schemaVersion": 1,
        "source": {
            "name": "National Diet Library Historical Recordings Collection",
            "attribution": "National Diet Library, Historical Recordings Collection",
            "url": "https://www.ndl.go.jp/en/dlib/standards/opendataset/",
            "licenseScope": "Public-domain bibliographic metadata only",
            "snapshotDate": "2026-02-02",
            "tsvSha256": pin.tsv_sha256,
            "tsvBytes": pin.tsv_bytes,
            "zipSha256": ZIP_SHA256,
            "recordCount": pin.record_count,
        },
        "records": [records[number] for number in sorted(records)],
    }
    return (json.dumps(result, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")


def main(pin: Snapshot = PIN) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tsv", help="local uncompressed TSV from the pinned release, or - for stdin")
    parser.add_argument("output", help="projected JSON path, or - for stdout")
    parser.add_argument("--check", action="store_true", help="compare output without writing")
    args = parser.parse_args()
    try:
        source_path = None if args.tsv == "-" else Path(args.tsv)
        output_path = None if args.output == "-" else Path(args.output)
        if source_path and output_path and source_path.resolve() == output_path.resolve():
            raise ValueError("Input and output must use different paths")
        if args.check and output_path is None:
            raise ValueError("--check requires an existing output file")
        if source_path is None:
            raw_tsv = sys.stdin.buffer.read(pin.tsv_bytes + 1)
        else:
            with source_path.open("rb") as source:
                raw_tsv = source.read(pin.tsv_bytes + 1)
        projection = build_snapshot(raw_tsv, pin)
        if args.check:
            with output_path.open("rb") as existing:
                matches = existing.read(len(projection) + 1) == projection
            if not matches:
                raise ValueError("Existing JSON differs from the verified projection")
        elif output_path is None:
            sys.stdout.buffer.write(projection)
        else:
            temporary = tempfile.NamedTemporaryFile(dir=output_path.parent, delete=False)
            temporary_path = Path(temporary.name)
            try:
                with temporary:
                    temporary.write(projection)
                temporary_path.replace(output_path)
            finally:
                temporary_path.unlink(missing_ok=True)
    except (OSError, ValueError, csv.Error) as error:
        parser.exit(1, f"{error}\n")
    print(
        f"{len(projection)} bytes, SHA-256 {hashlib.sha256(projection).hexdigest()}",
        file=sys.stderr,
    )


if __name__ == "__main__":
    main()
