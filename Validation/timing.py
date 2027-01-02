"""Condense local build 11/12 compact logs. Never echo document text or raw messages."""
import re
import sys


def summaries(lines):
    # A process can create successive audio units with the same request ID.
    records = []
    current = {}
    for line in lines:
        match = re.search(r'KokoroVoiceExtension\[(\d+):[^]]+\].*?Synthesis\] request=(\d+) (.+)', line)
        if not match:
            continue
        pid, number, message = match.groups()
        key = (pid, number)
        if key not in current or message.startswith('voice='):
            current[key] = {'id': pid + '/' + number, 'stage': 'start', 'events': {}}
            records.append(current[key])
        row = current[key]
        fields = dict(re.findall(r'\b(\w+)=(\d+)\b', message))
        for step in ('worker started', 'awaiting engine', 'engine ready', 'generating', 'retry split'):
            if message.startswith(step):
                row['stage'] = step
        if message.startswith('part='):
            row['stage'] = 'submitted'
            if fields.get('part') == '1':
                row['firstPartMs'] = fields.get('inferenceMs', '-')
                row['lead'] = fields.get('leading', '-')
                row['skip'] = fields.get('skip', '-')
            row['trail'] = fields.get('trailing', '-')
            row['drop'] = fields.get('drop', '-')
            for k in ('invalid', 'overRange'):
                if k in fields:
                    row[k] = int(row.get(k, 0)) + int(fields[k])
        if message.startswith('synthesis failed') or 'failed=true' in message:
            row['failed'] = True
        if message.startswith('awaiting-first-frames'):
            row['delayAt'] = row['stage']
        if message.startswith('primed'):
            row['primeMs'] = fields.get('ms', '-')
            row['primeFrames'] = fields.get('produced', '-')
        for event in ('primed', 'generated', 'underrun', 'drained', 'retired'):
            if message.startswith(event):
                row['events'][event] = fields
                reason = re.search(r'\breason=(cancel|replacement|reset|deallocate)\b', message)
                if reason:
                    row['reason'] = reason.group(1)
    for row in records:
        events = row['events']
        event = next((e for e in ('retired', 'drained', 'underrun', 'generated', 'primed') if e in events), 'partial')
        fields = events.get(event, {})
        if row.get('failed'):
            status = 'failed'
        elif int(fields.get('finalMs', 0)) and fields.get('produced') == fields.get('consumed'):
            status = 'drained'
        elif event == 'retired':
            status = 'early retirement'
        else:
            status = 'incomplete trace'
        summary = [row['id'], status]
        for name in ('primeMs', 'primeFrames', 'firstPartMs', 'delayAt', 'reason'):
            if name in row:
                summary.append(f'{name}={row[name]}')
        for name in ('firstAudioMs', 'maxWaitMs', 'padding', 'pauses', 'stalls', 'produced', 'consumed'):
            if name in fields:
                summary.append(f'{name}={fields[name]}')
        for name in ('lead', 'trail', 'skip', 'drop', 'invalid', 'overRange'):
            if name in row and row[name] != '-':
                summary.append(f'{name}={row[name]}')
        yield ' '.join(summary)


def test():
    tag = 'KokoroVoiceExtension[13738:abc] [com.kokorovoice.app.extension:Synthesis] request='
    events = ['9 voice=example', '9 generating part=1 chars=593', '9 awaiting-first-frames produced=0',
              '9 primed ms=8000 produced=0', '9 retired reason=cancel finalMs=0 produced=0 consumed=0',
              '10 voice=example', '10 part=1 inferenceMs=1510 leading=3 invalid=2',
              '10 retired finalMs=2000 produced=500 consumed=500 padding=0 failed=false',
              '10 voice=example', '10 synthesis failed', '11 worker started']
    rows = list(summaries([tag + line for line in events]))
    assert len(rows) == 4 and 'example' not in str(rows)
    assert all(s in rows[0] for s in ('early retirement', 'primeMs=8000', 'delayAt=generating', 'reason=cancel'))
    assert all(s in rows[1] for s in ('drained', 'padding=0', 'lead=3', 'invalid=2'))
    assert 'failed' in rows[2] and 'incomplete trace' in rows[3]
    print('Timing summary checks passed')


if __name__ == '__main__':
    if sys.argv[1:] == ['--test']:
        test()
    else:
        print('\n'.join(summaries(sys.stdin)) or 'No matching KokoroVoice synthesis events.')
