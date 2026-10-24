#!/usr/bin/env python3
"""Validate a private CSV/SQLite backup and stage binary RAW without changing live data."""
import argparse
import csv
import hashlib
import json
import math
import os
from pathlib import Path
import sqlite3
import struct
import uuid

HEADER = ['session_id', 'sequence', 'timestamp_unix_s', 'watch_uptime_s',
          'ax_m_s2', 'ay_m_s2', 'az_m_s2', 'gx_deg_s', 'gy_deg_s', 'gz_deg_s']
RECORD = struct.Struct('<Q8d')


def sha(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(block)
    return value.hexdigest()


def convert(source, destination, recording_id):
    canonical = str(uuid.UUID(recording_id)).upper()
    if canonical != recording_id:
        raise ValueError('Noncanonical recording ID')
    count = gaps = 0
    previous = None
    first = last = None
    with source.open(newline='', encoding='utf-8-sig') as stream, destination.open('xb') as output:
        os.chmod(destination, 0o600)
        rows = csv.reader(stream)
        if next(rows, None) != HEADER:
            raise ValueError('CSV header mismatch')
        output.write(b'SMKRAW03' + canonical.encode('ascii'))
        for row in rows:
            if len(row) != 10 or row[0].upper() != canonical or not row[1].isascii() or not row[1].isdigit():
                raise ValueError('Invalid row identity or sequence')
            sequence = int(row[1])
            values = tuple(map(float, row[2:]))
            if sequence > 2**63 - 1 or not all(map(math.isfinite, values)) or values[0] <= 0 or values[1] < 0:
                raise ValueError('Invalid numeric sample')
            if previous is not None and (sequence <= previous or values[0] <= last[0] or values[1] <= last[1]):
                raise ValueError('Nonincreasing sample')
            gaps += sequence - (previous if previous is not None else -1) - 1
            encoded = RECORD.pack(sequence, *values)
            # Check decoded numeric bits rather than accepting a lossy conversion.
            decoded = RECORD.unpack(encoded)
            if decoded[0] != sequence or struct.pack('<8d', *decoded[1:]) != struct.pack('<8d', *values):
                raise ValueError('Binary round trip failed')
            output.write(encoded)
            first = first if first is not None else values
            previous, last = sequence, values
            count += 1
        if not count:
            raise ValueError('Empty recording')
        output.flush()
        os.fsync(output.fileno())
    return {'sample_count': count, 'sequence_gaps': gaps, 'start_unix_s': first[0],
            'end_unix_s': last[0], 'sampling_hz': (count - 1) / (last[1] - first[1]) if count > 1 else None}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--backup', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    os.umask(0o077)
    expected = json.loads((args.backup / 'manifest.json').read_text())
    backed_up = {row['name']: row for row in expected['files']}
    db = sqlite3.connect((args.backup / 'research.sqlite').resolve().as_uri() + '?mode=ro', uri=True)
    recordings = db.execute('SELECT id,summary FROM recordings ORDER BY id').fetchall()
    db.close()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=False)
    converted = []
    for recording_id, summary_text in recordings:
        source = args.backup / 'raw' / (recording_id + '.csv')
        original = backed_up[source.name]
        if source.stat().st_size != original['bytes'] or sha(source) != original['sha256']:
            raise ValueError('Backup integrity mismatch: ' + recording_id)
        destination = args.output / (recording_id + '.bin')
        summary = convert(source, destination, recording_id)
        existing = json.loads(summary_text)
        for key, actual in summary.items():
            value = existing.get(key)
            if actual is None:
                if value is not None:
                    raise ValueError('Summary mismatch: ' + key)
            elif value is None or not math.isclose(float(value), actual, rel_tol=1e-12, abs_tol=1e-12):
                raise ValueError('Summary mismatch: ' + recording_id + ':' + key)
        converted.append({'id': recording_id, 'csv_sha256': original['sha256'],
                          'sha256': sha(destination), 'bytes': destination.stat().st_size, 'summary': summary})
    report = {'format': 'SMKRAW03', 'source_backup': str(args.backup), 'files': converted,
              'recordings': len(converted), 'binary_bytes': sum(row['bytes'] for row in converted)}
    with (args.output / 'manifest.json').open('x') as stream:
        json.dump(report, stream, indent=2)
        stream.flush()
        os.fsync(stream.fileno())
    print(json.dumps({key: value for key, value in report.items() if key != 'files'}))


if __name__ == '__main__':
    main()
