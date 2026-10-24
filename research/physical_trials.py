#!/usr/bin/env python3
"""Record physical test evidence and generate an honest pass/fail/incomplete report."""
import argparse
import json
import os
from pathlib import Path

import numpy as np
from data_tools import analyze, file_hash, read_labels, plot_quality, prepare


def cases():
    result = []
    for hz in (20, 50):
        for condition in ('stationary', 'wrist_motion', 'hand_to_mouth', 'wrist_lowering'):
            for repeat in (1, 2, 3):
                result.append({'id': f'rate-{hz}-{condition}-{repeat}', 'kind': 'sampling', 'hz': hz, 'condition': condition, 'seconds': 60})
        result.append({'id': f'online-{hz}', 'kind': 'online', 'hz': hz, 'condition': 'online_chunks', 'seconds': 3900})
        result.append({'id': f'boundary-{hz}', 'kind': 'boundary', 'hz': hz, 'condition': 'online_chunks', 'seconds': 3900})
    result.append({'id': 'offline', 'kind': 'offline', 'seconds': 3900, 'condition': 'offline_chunks'})
    for condition in ('leave_watch_app', 'watch_restart', 'phone_restart', 'disconnect_reconnect', 'deferred_stop'):
        result.append({'id': condition, 'kind': 'interruption', 'condition': 'interruptions'})
    result.append({'id': 'labels', 'kind': 'labels', 'condition': 'labels'})
    return result


def load_events(paths, base):
    events, seen = [], set()
    for path in paths:
        for line in (base / path).resolve().read_text().splitlines():
            event = json.loads(line)
            signature = json.dumps(event, sort_keys=True)
            if signature not in seen:
                seen.add(signature); events.append(event)
    return events


def evaluate(case, evidence, base, output):
    if not evidence:
        return {'status': 'incomplete', 'reasons': ['No physical trial evidence attached.']}
    missing, failures, metrics = [], [], {}
    if not evidence.get('physical_devices_confirmed'):
        missing.append('Physical device identity/setup not confirmed.')
    if not evidence.get('observed_condition_confirmed'):
        missing.append('Operator has not confirmed the prescribed condition/movements.')
    manifest_path = (base / evidence['manifest']).resolve()
    manifest = json.loads(manifest_path.read_text())
    chunks = sorted(manifest['chunks'], key=lambda entry: entry['metadata'].get('chunk_index', -1))
    reports, arrays = [], []
    if not chunks:
        raise ValueError('Empty manifest')
    context = chunks[0]['metadata']
    collection = context['collection_id']
    if not context.get('participant_id') or context.get('wearing_wrist') not in ('left', 'right') or context.get('dominant_hand') not in ('left', 'right'):
        missing.append('Participant and wrist/hand metadata missing; explicit ownership confirmation required.')
    if any(c['metadata'].get('sensor_source') != 'CMDeviceMotion' for c in chunks) or manifest.get('synthetic'):
        raise ValueError('Synthetic/non-Apple sensor data cannot establish physical acceptance')
    if any(c['metadata'].get('collection_id') != collection for c in chunks):
        failures.append('Mixed collection identities.')
    if any(c['metadata'].get('trial_condition') != case['condition'] for c in chunks):
        failures.append('Trial condition metadata does not match the assigned case.')
    hz = context.get('requested_hz')
    if hz not in (20, 50) or ('hz' in case and hz != case['hz']):
        raise ValueError('Requested sampling rate does not match case')
    for index, chunk in enumerate(chunks):
        raw = (manifest_path.parent / chunk['raw']).resolve()
        report, rows = analyze(raw, hz, 2 / hz)
        if chunk.get('sha256') != report['sha256']:
            failures.append('Manifest/phone RAW hash mismatch.')
        if not report['coverage_pass'] or report['sequence_gaps']:
            failures.append(f"Chunk {index} has timing/sequence coverage failures.")
        if not .96 * hz <= (report['measured_average_hz'] or 0) <= 1.04 * hz:
            failures.append(f"Chunk {index} average Hz outside initial acceptance range.")
        if case['kind'] != 'sampling' and chunk['metadata'].get('chunk_index') != index:
            failures.append('Chunk indices missing or duplicated.')
        arrays.append(rows); reports.append(report)
        stem = f"{case['id']}-chunk-{index}"
        (output / f'{stem}.json').write_text(json.dumps(report, indent=2) + '\n')
        plot_quality(report, rows, output / f'{stem}.png')
    rows = np.concatenate(arrays)
    span = float(rows[-1, 2] - rows[0, 2])
    metrics.update(duration_s=span, chunks=len(chunks), samples=sum(r['sample_count'] for r in reports),
                   measured_hz=[r['measured_average_hz'] for r in reports], sha256=[r['sha256'] for r in reports])
    if np.any(np.diff(rows[:, 2]) <= 0) or np.any(np.diff(rows[:, 1]) <= 0):
        failures.append('Chunks contain overlapping/reversed timestamps.')
    if np.any(np.diff(rows[:, 2]) > 2 / hz + 1e-9):
        failures.append('Collection contains sensor gaps, including across boundaries.')
    if case.get('seconds') and span < case['seconds'] - 1:
        failures.append('Prescribed continuous duration not reached; do not join independent recordings to claim acceptance.')
    events = load_events(evidence.get('traces', []), base)
    watched = [e for e in events if e.get('collection_id') == collection]
    if case['kind'] in ('online', 'offline', 'boundary'):
        if any(abs(report['duration_s'] - 1800) > 2 for report in reports[:2]):
            failures.append('The first two chunks are not approximately 30 minutes.')
        if len({report['session_id'] for report in reports}) != len(chunks):
            failures.append('Duplicate chunk identities.')
        if len(chunks) != 3:
            failures.append('65-minute trial does not contain two full chunks and a final short chunk.')
    server_dir = evidence.get('server_raw_directory')
    for index, (chunk, report) in enumerate(zip(chunks, reports)):
        sid = report['session_id']
        closed = [e for e in watched if e.get('side') == 'watch' and e.get('session_id') == sid and e.get('event') in ('chunk_closed', 'transfer_queued')]
        matching = [e for e in closed if e.get('sha256') == report['sha256'] and e.get('bytes') == report['bytes']]
        if closed and not matching:
            failures.append(f'Watch origin hash/size differs from phone RAW for chunk {index}.')
        elif not matching:
            missing.append(f'Watch origin hash/size trace missing for chunk {index}.')
        receipts = [e for e in events if e.get('side') == 'phone' and e.get('session_id') == sid and e.get('event') == 'receipt_durable' and e.get('sha256') == report['sha256'] and e.get('bytes') == report['bytes']]
        released = [e for e in watched if e.get('session_id') == sid and e.get('event') == 'chunk_released']
        if not receipts or not released:
            missing.append(f'Durable receipt/release evidence missing for chunk {index}.')
        if matching and released:
            latency = min(e['uptime_s'] for e in released) - min(e['uptime_s'] for e in matching)
            metrics.setdefault('watch_close_to_release_s', []).append(latency)
            next_closed = [e for e in watched if index + 1 < len(reports) and e.get('event') == 'chunk_closed' and e.get('session_id') == reports[index + 1]['session_id']]
            if case['kind'] == 'online' and index < 2:
                if not next_closed:
                    missing.append('Next chunk close time missing for online acknowledgement check.')
                elif min(e['uptime_s'] for e in released) >= min(e['uptime_s'] for e in next_closed):
                    failures.append('Online chunk was not acknowledged before the next chunk closed.')
        if server_dir:
            server = (base / server_dir / f'{sid}.csv').resolve()
            if not server.exists():
                missing.append(f'Server RAW missing for {sid}.')
            elif file_hash(server) != report['sha256']:
                failures.append('Downloaded server RAW differs from Watch/phone bytes.')
        else:
            missing.append('Server-download evidence not attached.')
    if case['kind'] in ('online', 'offline', 'boundary'):
        for side in ('watch', 'phone'):
            resources = sorted([e for e in watched if e.get('event') == 'resources' and e.get('side') == side], key=lambda e: e['uptime_s'])
            if not resources:
                missing.append(f'{side} resource measurements missing.'); continue
            memory = [e['resident_bytes'] for e in resources if 'resident_bytes' in e]
            free = [e['free_bytes'] for e in resources if 'free_bytes' in e]
            if not memory or not free:
                missing.append(f'{side} memory/free-space metrics unavailable.')
            metrics[f'{side}_peak_resident_bytes'] = max(memory) if memory else None
            metrics[f'{side}_min_free_bytes'] = min(free) if free else None
            battery = [e for e in resources if 0 <= e.get('battery', -1) <= 1]
            if len(battery) > 1 and battery[-1]['uptime_s'] > battery[0]['uptime_s']:
                metrics[f'{side}_battery_percentage_points_per_hour'] = 100 * (battery[0]['battery'] - battery[-1]['battery']) * 3600 / (battery[-1]['uptime_s'] - battery[0]['uptime_s'])
            else:
                missing.append(f'{side} battery measurements insufficient.')
        if not evidence.get('devices_uncharged_confirmed'):
            missing.append('Charging state not confirmed; battery result cannot be accepted.')
    if case['kind'] == 'offline':
        if not evidence.get('offline_connectivity_confirmed'):
            missing.append('Operator has not confirmed disabled phone radios/unreachable WatchConnectivity.')
        resources = [e for e in watched if e.get('event') == 'resources' and e.get('side') == 'watch']
        if not any(e.get('reachable') is False and e.get('pending_bytes', 0) > 0 for e in resources):
            missing.append('Offline pending-file evidence missing.')
        reconnected = evidence.get('reconnected_watch_uptime_s')
        if reconnected is None:
            missing.append('Reconnection uptime and 30-minute observation missing.')
        else:
            release = [e for e in watched if e.get('event') == 'chunk_released']
            if len({e.get('session_id') for e in release}) < len(chunks) or max(e['uptime_s'] for e in release) > reconnected + 1800:
                missing.append('Backlog did not demonstrably clear within 30 minutes.')
    if case['kind'] in ('boundary', 'labels'):
        label_path = evidence.get('observer_events')
        if not label_path:
            missing.append('Observer timestamps not attached.')
        else:
            labels = [label for label in read_labels(base / label_path) if label['collection_id'] == collection]
            prepare(manifest_path, output / (case['id'] + '-alignment'), hz, 2 / hz, base / label_path)
            if case['kind'] == 'boundary':
                boundary = reports[1]['start_unix_s'] if len(reports) > 1 else None
                if boundary is None or not any(e['start_unix_s'] < boundary < e['end_unix_s'] for e in labels):
                    failures.append('No observed event spans the actual first chunk boundary.')
            else:
                if not {'idle', 'simulated_straw', 'drinking', 'eating'} <= {e['activity'] for e in labels}:
                    missing.append('Protocol activity labels incomplete.')
                if not evidence.get('spoon_fork_snacks_confirmed'):
                    missing.append('Spoon/fork/small-snack coverage unconfirmed.')
    if case['kind'] == 'interruption':
        if not evidence.get('interruption_observations_confirmed'):
            missing.append('Stop reason, recovery, ownership and later-session isolation not confirmed.')
        metrics['stop_reasons'] = [chunk['metadata'].get('stop_reason') for chunk in chunks]
        if not any(metrics['stop_reasons']):
            missing.append('Explicit interruption stop reasons missing.')
    return {'status': 'fail' if failures else 'incomplete' if missing else 'pass',
            'reasons': list(dict.fromkeys(failures + missing)), 'metrics': metrics}


def write_report(run_path, output):
    state = json.loads(run_path.read_text()); base = run_path.parent
    output.mkdir(parents=True, exist_ok=True)
    results = {}
    for case in cases():
        try:
            results[case['id']] = evaluate(case, state.get('evidence', {}).get(case['id']), base, output)
        except (ValueError, KeyError, OSError) as error:
            results[case['id']] = {'status': 'incomplete', 'reasons': [f'Evidence invalid/unavailable: {error}']}
    (output / 'results.json').write_text(json.dumps(results, indent=2) + '\n')
    lines = ['# Physical Watch/iPhone validation', '', 'Only measured physical evidence can pass. No model training.', '',
             '## Setup', '', '```json', json.dumps(state.get('setup', {}), indent=2), '```', '',
             '## Results', '', '| Test | Status | Evidence or remaining issue |', '| --- | --- | --- |']
    for case, result in results.items():
        reason = '; '.join(result.get('reasons', [])) or 'Attached measurements meet the initial criteria.'
        lines.append(f"| {case} | **{result['status']}** | {reason.replace('|', '/')} |")
    for case, result in results.items():
        if not result.get('metrics'):
            continue
        lines.extend(['', f'## Measured evidence: {case}', '', '```json',
                      json.dumps(result['metrics'], indent=2), '```', ''])
        evidence = state['evidence'][case]
        manifest_path = (base / evidence['manifest']).resolve()
        lines.append(f"[Preserved collection manifest]({os.path.relpath(manifest_path, output)})")
        manifest = json.loads(manifest_path.read_text())
        for index, chunk in enumerate(sorted(manifest['chunks'], key=lambda e: e['metadata'].get('chunk_index', -1))):
            raw = (manifest_path.parent / chunk['raw']).resolve()
            lines.extend(['', f"[Chunk {index} RAW]({os.path.relpath(raw, output)}) · [Cadence JSON]({case}-chunk-{index}.json)",
                          '', f'![Chunk {index} cadence and six axes]({case}-chunk-{index}.png)'])
        for trace in evidence.get('traces', []):
            lines.extend(['', f"[Diagnostic trace]({os.path.relpath((base / trace).resolve(), output)})"])
        for plot in sorted((output / (case + '-alignment')).glob('*.png')):
            lines.extend(['', f'![Boundary/activity alignment]({os.path.relpath(plot, output)})'])
    lines.extend(['', '## One-hour gate', '',
                  'One-hour testing stays locked until all sampling and both online/boundary trials plus offline recovery pass. Battery is reported without an invented numerical budget.', '',
                  'Software fixture passes do not establish physical sampling, battery, radio transport or observer-ground-truth acceptance.'])
    (output / 'report.md').write_text('\n'.join(lines) + '\n')
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    init = sub.add_parser('init'); init.add_argument('run', type=Path)
    attach = sub.add_parser('attach'); attach.add_argument('run', type=Path); attach.add_argument('case', choices=[c['id'] for c in cases()]); attach.add_argument('evidence', type=Path)
    report = sub.add_parser('report'); report.add_argument('run', type=Path); report.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    if args.command == 'init':
        if args.run.exists(): parser.error('run already exists')
        args.run.parent.mkdir(parents=True, exist_ok=True)
        args.run.write_text(json.dumps({'schema_version': 1, 'setup': {'physical_trials': 'not yet measured'}, 'evidence': {}, 'cases': cases()}, indent=2) + '\n')
    elif args.command == 'attach':
        state = json.loads(args.run.read_text()); evidence = json.loads(args.evidence.read_text())
        state['evidence'][args.case] = evidence
        args.run.write_text(json.dumps(state, indent=2) + '\n')
    else:
        result = write_report(args.run, args.output)
        print({status: sum(row['status'] == status for row in result.values()) for status in ('pass', 'fail', 'incomplete')})


if __name__ == '__main__':
    main()
