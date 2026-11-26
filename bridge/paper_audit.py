"""Bitácora append-only con verificación y exportación JSON Lines."""
import argparse
import hashlib
import json
import sqlite3
from pathlib import Path

GENESIS = "0" * 64


def digest(previous, payload):
    return hashlib.sha256((previous + "\n" + payload).encode()).hexdigest()


def initialize(db):
    db.executescript("""
        CREATE TABLE IF NOT EXISTS paper_audit (
          sequence INTEGER PRIMARY KEY, payload TEXT NOT NULL,
          previous TEXT NOT NULL, digest TEXT NOT NULL UNIQUE
        );
        CREATE TRIGGER IF NOT EXISTS paper_audit_no_update
          BEFORE UPDATE ON paper_audit BEGIN SELECT RAISE(ABORT, 'audit append-only'); END;
        CREATE TRIGGER IF NOT EXISTS paper_audit_no_delete
          BEFORE DELETE ON paper_audit BEGIN SELECT RAISE(ABORT, 'audit append-only'); END;
    """)


def append(db, payload):
    last = db.execute("SELECT digest FROM paper_audit ORDER BY sequence DESC LIMIT 1").fetchone()
    previous = last[0] if last else GENESIS
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    db.execute("INSERT INTO paper_audit (payload, previous, digest) VALUES (?,?,?)",
               (encoded, previous, digest(previous, encoded)))


def rows(db):
    previous = GENESIS
    for expected, (sequence, payload, link, checksum) in enumerate(db.execute(
            "SELECT sequence,payload,previous,digest FROM paper_audit ORDER BY sequence"), 1):
        if sequence != expected or link != previous or checksum != digest(link, payload):
            raise ValueError("La cadena de auditoría PAPER no coincide")
        previous = checksum
        yield dict(sequence=sequence, data=json.loads(payload), previous=link, digest=checksum)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("database", type=Path)
    args = parser.parse_args()
    with sqlite3.connect(args.database.resolve().as_uri() + "?mode=ro", uri=True) as db:
        verified = list(rows(db))
    for row in verified:
        print(json.dumps(row, ensure_ascii=False, sort_keys=True))


if __name__ == "__main__":
    main()
