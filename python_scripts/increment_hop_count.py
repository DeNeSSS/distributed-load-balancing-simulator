import argparse
import json
from pathlib import Path


def increment_hop_counts(value):
    if isinstance(value, dict):
        updated = 0
        for key, item in value.items():
            if key == "hop_count":
                if isinstance(item, bool) or not isinstance(item, int):
                    raise ValueError(f"hop_count must be an integer, got {item!r}")
                value[key] = item + 1
                updated += 1
            else:
                updated += increment_hop_counts(item)
        return updated

    if isinstance(value, list):
        return sum(increment_hop_counts(item) for item in value)

    return 0


def main():
    parser = argparse.ArgumentParser(
        description="Increment every hop_count in measurements/*_g.json files."
    )
    parser.add_argument(
        "--dir",
        type=Path,
        default=Path(__file__).resolve().parent.parent / "measurements",
        help="Root directory to search (defaults to the repository measurements/).",
    )
    args = parser.parse_args()

    if not args.dir.is_dir():
        parser.error(f"not a directory: {args.dir}")

    files = sorted(args.dir.rglob("*_g.json"))
    if not files:
        parser.error(f"no *_g.json files found under {args.dir}")

    changes = []
    for path in files:
        data = json.loads(path.read_text(encoding="utf-8"))
        count = increment_hop_counts(data)
        if count:
            changes.append((path, data, count))

    for path, data, _ in changes:
        path.write_text(
            json.dumps(data, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )

    total = sum(count for _, _, count in changes)
    print(f"Updated {total} hop_count value(s) in {len(changes)} file(s).")


if __name__ == "__main__":
    main()
