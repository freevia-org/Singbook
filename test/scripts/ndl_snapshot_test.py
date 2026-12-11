import hashlib
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tool.ndl.build_snapshot import COLUMNS, MAX_FIELD_CODE_UNITS, Snapshot, build_snapshot, main


def fixture(*rows):
    lines = ["\t".join(COLUMNS), *("\t".join(row) for row in rows)]
    return ("\r\n".join(lines) + "\r\n").encode("utf-8-sig")


def pin_for(raw, count):
    return Snapshot(hashlib.sha256(raw).hexdigest(), len(raw), count)


ROW = (
    "info:ndljp/pid/200", '歌||別題「歌」 ("Song")', "演奏：甲||作詞：乙",
    "架空出版", "1935-02", "001-A", "歌曲", "公開", "権利区分の例",
)


class NdlSnapshotTest(unittest.TestCase):
    def test_projection_preserves_fields_and_numeric_order(self):
        earlier = ("info:ndljp/pid/9", *ROW[1:])
        raw = fixture(ROW, earlier)
        pin = pin_for(raw, 2)
        projection = build_snapshot(raw, pin)
        self.assertEqual(projection, build_snapshot(raw, pin))
        self.assertTrue(projection.endswith(b"\n"))
        self.assertFalse(projection.startswith(b"\xef\xbb\xbf"))
        value = json.loads(projection)
        self.assertEqual(value["schemaVersion"], 1)
        self.assertEqual(value["source"]["tsvSha256"], pin.tsv_sha256)
        self.assertEqual(value["source"]["recordCount"], 2)
        self.assertEqual(value["records"], [
            dict(zip(COLUMNS.values(), earlier)), dict(zip(COLUMNS.values(), ROW)),
        ])

    def test_rejects_unverified_input_before_decoding(self):
        raw = fixture(ROW)
        pin = pin_for(raw, 1)
        with self.assertRaisesRegex(ValueError, "byte TSV"):
            build_snapshot(raw[:-1], pin)
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            build_snapshot(b"\xff" + raw[1:], pin)
        with self.assertRaisesRegex(ValueError, "Expected 2 records"):
            build_snapshot(raw, pin_for(raw, 2))

    def test_rejects_schema_and_identity_violations(self):
        malformed = [
            (b"unexpected header\n", "header"),
            (fixture((*ROW, "extra")), "column count"),
            (fixture(("info:ndljp/pid/01", *ROW[1:])), "Invalid persistent"),
            (fixture(ROW, ROW), "Duplicate persistent"),
            (fixture((ROW[0], "🙂" * (MAX_FIELD_CODE_UNITS // 2 + 1), *ROW[2:])), "Invalid field"),
            (fixture((ROW[0], "a\0b", *ROW[2:])), "Invalid field"),
            (fixture((ROW[0], "a\u009fb", *ROW[2:])), "Invalid field"),
            (fixture((ROW[0], "a\ufeffb", *ROW[2:])), "Invalid field"),
            (fixture((ROW[0], " || ", *ROW[2:])), "Missing title"),
        ]
        for raw, message in malformed:
            with self.subTest(message=message), self.assertRaisesRegex(ValueError, message):
                build_snapshot(raw, pin_for(raw, 1))

    def test_cli_streams_verified_projection(self):
        raw = fixture(ROW)
        pin = pin_for(raw, 1)
        input_stream = io.TextIOWrapper(io.BytesIO(raw))
        output_stream = io.TextIOWrapper(io.BytesIO())
        status_stream = io.StringIO()
        with (
            patch("sys.argv", ["build_snapshot", "-", "-"]),
            patch("sys.stdin", input_stream),
            patch("sys.stdout", output_stream),
            patch("sys.stderr", status_stream),
        ):
            main(pin)
        self.assertEqual(output_stream.buffer.getvalue(), build_snapshot(raw, pin))
        self.assertIn("SHA-256", status_stream.getvalue())
        input_stream.close()
        output_stream.close()

    def test_cli_verifies_exact_existing_bytes_without_rewriting(self):
        raw = fixture(ROW)
        pin = pin_for(raw, 1)
        with tempfile.TemporaryDirectory() as folder, patch("sys.stderr", io.StringIO()):
            tsv = Path(folder) / "input.tsv"
            output = Path(folder) / "output.json"
            tsv.write_bytes(raw)
            arguments = ["build_snapshot", str(tsv), str(output)]
            with patch("sys.argv", arguments):
                main(pin)
            self.assertEqual(output.read_bytes(), build_snapshot(raw, pin))
            with patch("sys.argv", [*arguments, "--check"]):
                main(pin)
                changed = output.read_bytes() + b"\n"
                output.write_bytes(changed)
                with self.assertRaises(SystemExit) as failure:
                    main(pin)
            self.assertEqual(failure.exception.code, 1)
            self.assertEqual(output.read_bytes(), changed)


if __name__ == "__main__":
    unittest.main()
