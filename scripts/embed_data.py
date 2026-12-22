"""Embed the cleaned CSV files into index.html as JavaScript arrays.

Run from the project root after any change to the cleaned data:
    python3 scripts/embed_data.py

Replaces everything between the BEGIN/END EMBEDDED DATA markers in index.html.
Uses only the Python standard library.
"""
import csv
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HTML = ROOT / "index.html"

DATASETS = [
    ("bike", "Seoul Bike Sharing Demand (cleaned)", ROOT / "data" / "seoul_bike_clean.csv"),
    ("oulad", "OULAD BBB 2014J (cleaned)", ROOT / "data" / "oulad_bbb2014j_clean.csv"),
]


def parse_value(text):
    """Convert a CSV field to int, float, or str."""
    try:
        return int(text)
    except ValueError:
        try:
            return float(text)
        except ValueError:
            return text


def load(path):
    with open(path, newline="", encoding="utf-8") as f:
        reader = csv.reader(f)
        columns = next(reader)
        rows = [[parse_value(v) for v in row] for row in reader]
    types = []
    for j in range(len(columns)):
        numeric = all(isinstance(r[j], (int, float)) for r in rows)
        types.append("numeric" if numeric else "categorical")
    return columns, types, rows


def main():
    parts = ["const DATA = {};"]
    for key, name, path in DATASETS:
        columns, types, rows = load(path)
        body = ",\n".join(json.dumps(r, separators=(",", ":")) for r in rows)
        parts.append(
            f"DATA.{key} = {{\n"
            f"  name: {json.dumps(name)},\n"
            f"  source: {json.dumps(path.relative_to(ROOT).as_posix())},\n"
            f"  columns: {json.dumps(columns)},\n"
            f"  types: {json.dumps(types)},\n"
            f"  rows: [\n{body}\n]}};"
        )
        print(f"{key}: {len(rows)} rows x {len(columns)} columns from {path.name}")
    block = "/*BEGIN EMBEDDED DATA*/\n" + "\n".join(parts) + "\n/*END EMBEDDED DATA*/"

    html = HTML.read_text(encoding="utf-8")
    pattern = re.compile(r"/\*BEGIN EMBEDDED DATA\*/.*?/\*END EMBEDDED DATA\*/", re.S)
    if len(pattern.findall(html)) != 1:
        raise SystemExit("index.html must contain exactly one embedded-data block")
    HTML.write_text(pattern.sub(lambda _: block, html), encoding="utf-8")
    print(f"Updated {HTML.name} ({HTML.stat().st_size / 1024:.0f} KB)")


if __name__ == "__main__":
    main()
