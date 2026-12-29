"""Check the indexed public examples independently of Swift and the engine."""
import hashlib
import hmac
import json
import math
import struct
import subprocess

from prepare_candidate import FIXTURES, profile, verify


def check(actual, expected, label):
    if actual != expected:
        raise SystemExit(f'Vector mismatch in {label}.')


def be(number, count):
    return number.to_bytes(count, 'big')


def aes(key, payload, iv=None, mode='ecb', decrypt=False):
    # Only public test material from the canonical indexed fixture is allowed.
    command = ['/usr/bin/openssl', 'enc', f'-aes-{len(key)*8}-{mode}', '-nopad',
               '-nosalt', '-K', key.hex(), '-d' if decrypt else '-e']
    if iv is not None:
        command.extend(['-iv', iv.hex()])
    return subprocess.check_output(command, input=payload)


def control_record(key, iv, message, index):
    body = be(len(message), 2) + message + bytes((-(len(message) + 22)) % 16)
    digest = hashlib.sha1(be(index, 4) + body).digest()
    return aes(key, body + digest, iv, 'cbc')


def verify_control(example, epochs):
    session = bytes.fromhex(example['session'])
    stream = bytes.fromhex(example['stream'])
    initial = bytes.fromhex(example['iv'])
    wrapped = aes(session, stream + initial)
    check(wrapped.hex(), example['wrappedStream'] + example['wrappedIV'], 'stream and IV')
    previous = initial
    for counter, record in enumerate(example['records']):
        encrypted = control_record(stream, previous, bytes.fromhex(record['plain']), counter)
        check(encrypted.hex(), record['protected'], 'chained control')
        previous = encrypted[-16:]

    check((be(1, 4) + wrapped).hex(), epochs['first']['offer'], 'first envelope')
    for name in ['first', 'rotated']:
        epoch = epochs[name]
        envelope = bytes.fromhex(epoch['offer'])
        check(envelope[:4], be(1, 4), 'version')
        material = aes(session, envelope[4:], decrypt=True)
        check(len(material), 32, 'material length')
        key, iv = material[:16], material[16:]
        check(stream == key, name == 'first', 'key rotation')
        message = bytes.fromhex(epoch['payload'])
        encrypted = control_record(key, iv, message, 0)
        check((be(len(encrypted), 2) + encrypted).hex(), epoch['frame'], name)
        if name == 'first':
            other = control_record(key, iv, message, 3)
            check((be(len(other), 2) + other).hex(), epochs['unexpectedInitialCounter'], 'counter 3')


def cursor_messages():
    manifest = json.loads((FIXTURES / 'manifest.json').read_bytes())
    entry, = (item for item in manifest['fixtures'] if item['path'] == 'vnc-desktop-tunnel-v0.1.json')
    tunnel = json.loads((FIXTURES / entry['path']).read_bytes())
    verify(json.dumps(tunnel, sort_keys=True, separators=(',', ':')).encode(),
           entry['canonicalSHA256'], 'desktop tunnel')
    images = {v['name']: v for v in tunnel['appleCursorCases'] + tunnel['cursorWireCases']}
    points = tunnel['cursorPositionOwnership']

    def rect(encoding, point=(0, 0), size=(0, 0), data=b''):
        return struct.pack('>HHHHi', *point, *size, encoding) + data

    def shape(name):
        item = images[name]
        return rect(item['encoding'], item['hotspot'], item['size'], bytes(item['payload']))

    def update(*rectangles):
        return be(len(rectangles), 4) + b''.join(rectangles)

    first = rect(1100, points['firstHostPoint'])
    second = rect(-232, points['nextHostPoint'])
    apple = shape('fractional-alpha')
    select = rect(1104, data=apple[12:16] + bytes(4))
    rich = shape('rich-mask-row-padding')
    fragmented = update(rich, first)
    marker = be(1010, 4)
    return {
        'cursorLive': [update(first, apple), update(shape('sync-flushed')),
                       update(shape('x-cursor-colors-and-row-padding')), update(select),
                       update(rect(1104, data=marker + bytes(4))), update(second),
                       fragmented[:19], fragmented[19:], update(shape('transparent-rich-cursor')),
                       update(rect(-239)), update(rect(1100, (2560, 0))), update(first)],
        'cursorMixed': [update(first, rect(1105))],
        'cursorTrailing': [update(first) + update(second)],
        'cursorLength': [update(apple[:16] + be(512 * 1024 + 1, 4))],
        'cursorCompression': [update(apple[:-1] + bytes(1))],
        'cursorCount': [update(*([first] * 65))],
        'cursorHotspot': [update(rect(-239, (9, 1), (9, 2), rich[12:]))],
        'cursorSize': [update(rect(-240, size=(257, 2)))],
    }


def verify_transition(example, epochs, transition, geometry, cursor):
    key = bytes.fromhex(example['stream'])
    initial = bytes.fromhex(epochs['first']['frame'])[-16:]

    def follow(records, iv, first):
        for counter, record in enumerate(records, first):
            message = bytes.fromhex(record['plain'])
            encrypted = control_record(key, iv, message, counter)
            check((be(len(encrypted), 2) + encrypted).hex(), record['frame'], f'layout record {counter}')
            iv = encrypted[-16:]
        return iv

    native = transition['nativeMirror']
    check(native['selectionMS'], 500, 'primary timeout')
    check(bytes.fromhex(native['request']), struct.pack('>B3xI', 13, 5), 'primary request')
    sizes = {'native5K': (5120, 2880), 'portrait5K': (2880, 5120), 'over5K': (5120, 2882),
             'headless': (1920, 1080), 'headlessCombined': (1920, 1080)}
    declined = {'ambiguousOrigin', 'duplicateID', 'noReply'}
    selected = {'primary', 'primaryReordered', 'wrongSelector', 'changedGeometry', 'wrongExtent'}
    check(set(native['cases']), set(sizes) | declined | selected, 'native mirror coverage')
    for name, trial in native['cases'].items():
        records = trial['records']
        follow(records, initial, 1)
        check(records[1]['plain'], transition['before'][1]['plain'], name)
        size = sizes.get(name, (8144, 2134))
        check(bytes.fromhex(trial['reply'])[8:12], struct.pack('>HH', *size), name)
        body = bytes.fromhex(records[0]['plain'])[18:]
        check(struct.unpack_from('>HH', body, 6), size, name)
        if name in sizes:
            check(struct.unpack_from('>HH', body, 52), size[::-1], name)
        else:
            check(struct.unpack_from('>IIH', body, 10), (0xffffffff, 4, 2), name)
            ids = [struct.unpack_from('>I', body, i)[0] for i in (36, 92)]
            check(ids, [9, 5] if name == 'primaryReordered' else [5, 5 if name == 'duplicateID' else 9], name)
            check(sum(body[i:i+4] == bytes(4) for i in (40, 96)), 2 if name == 'ambiguousOrigin' else 1, name)
        if name in selected:
            expected = bytearray(body)
            struct.pack_into('>HHI', expected, 6, 5118 if name == 'wrongExtent' else 5120,
                             2134, 9 if name == 'wrongSelector' else 5)
            if name == 'changedGeometry':
                struct.pack_into('>H', expected, 108, 2048)
            check(bytes.fromhex(records[2]['plain'])[18:], expected, name)
        if name not in declined:
            check(records[-1]['plain'], epochs['first']['payload'], name)
    check(len(transition['before']), 2, 'initial display and answer')
    check(len(transition['after']), 3, 'replacement display and negotiation')
    check(transition['after'][1]['plain'], epochs['first']['payload'], 'same UDP bindings')
    check(transition['after'][2]['plain'], transition['before'][1]['plain'], 'answer shape')
    previous = follow(transition['before'], initial, 1)
    mirror = transition['mirror']
    signed = {'wideSigned', 'wideSignedExtended'}
    wide = {'wideMultiple', 'wideOutOfBounds'} | signed
    fixtures = json.loads((FIXTURES / 'manifest.json').read_bytes())['fixtures']
    entry, = (f for f in fixtures if f['path'] == 'ios-dynamic-resolution-prototype-v1.json')
    layouts = json.loads((FIXTURES / entry['path']).read_bytes())
    catalogue = layouts['selectedCatalogueLayouts']['catalogueHex']
    profiles = {'headless': ('bodyHex', 1), 'headlessCombined': ('combinedBodyHex', 5)}
    check(set(transition['headlessVirtualFrames']), set(profiles), 'headless profile coverage')
    for name, (field, flags) in profiles.items():
        records = native['cases'][name]['records']
        body = bytes.fromhex(records[0]['plain'])[18:]
        check(body.hex(), layouts['headlessDesktop'][field], 'shared headless desktop')
        check(struct.unpack_from('>5H4xIH', body), (5, 1920, 1080, 1920, 1080, flags, 1), 'headless header')
        check(struct.unpack_from('>8H', body, 40), (0, 0, 1080, 1920) * 2, 'headless rectangles')
        frames = transition['headlessVirtualFrames'][name]
        check(len(frames), len(transition['after']), 'headless replacement')
        follow([dict(plain=r['plain'], frame=f) for r, f in zip(transition['after'], frames)],
               bytes.fromhex(records[1]['frame'])[-16:], 3)
    check(set(mirror), {'single', 'multiple', 'fractional', 'truncated'} | wide, 'physical profiles')
    check(mirror['single'][:2], transition['before'], 'original capture')
    check(bytes.fromhex(transition['wideMirrorReply'])[8:12], struct.pack('>HH', 8144, 2134), 'wide ServerInit')
    for name, records in mirror.items():
        check(len(records), 3, 'layout, answer and repeated port announcement')
        check(records[1]['plain'], transition['before'][1]['plain'], 'first answer')
        check(records[2]['plain'], epochs['first']['payload'], 'same ports')
        layout = bytes.fromhex(records[0]['plain'])
        body = layout[18:]
        check(layout[16:18], be(len(body), 2), 'layout envelope')
        word = lambda offset: int.from_bytes(body[offset:offset + 2], 'big')
        if name in signed:
            suffix = bytes(range(32)) if name == 'wideSignedExtended' else b''
            check(body, bytes.fromhex(catalogue) + suffix, name)
            check(struct.unpack('>4h', body[96:104]), (85, -1512, 1067, 0), 'left monitor')
        elif name in wide:
            check(struct.unpack('>5H', body[:10]), (5, 4072, 1067, 8144, 2134), name)
            check((word(18), len(body), body[132:]), (2, 164, bytes(range(32))), name)
            check(struct.unpack('>8H', body[40:56]), (0, 1512, 1067, 4072, 0, 3024, 2134, 8144), name)
            right = 8145 if name == 'wideOutOfBounds' else 3024
            check(struct.unpack('>8H', body[96:112]), (85, 0, 1067, 1512, 170, 0, 2134, right), name)
        else:
            check((word(0), word(6), word(8)), (5, 2560, 1600), name)
            check(word(18), 2 if name in ('multiple', 'truncated') else 1, name)
            check(len(body) == 20 + 56 * word(18), name != 'truncated', name)
            check((word(2), word(4)), (1024, 640) if name == 'fractional' else (1280, 800), name)
        follow(records, initial, 1)
    check(transition['mirrorRetryMS'], [1000, 2000], 'Mirror retry delays')
    check([(r['busyMS'], r['attempts'], r['ready']) for r in transition['mirrorBusyTrials']],
          [(750, 1, True), (1500, 2, True), (3000, 3, True), (10000, 3, False)], 'Mirror startup')
    check((transition['mirrorBusyMS'], transition['mirrorReleaseMS']), (750, 1000), 'Mirror retirement')
    check(set(transition['wideVirtualFrames']), wide - {'wideOutOfBounds'}, 'covered physical profiles')
    for name, frames in transition['wideVirtualFrames'].items():
        check(len(frames), len(transition['after']), name)
        iv = bytes.fromhex(mirror[name][1]['frame'])[-16:]
        follow([dict(plain=r['plain'], frame=f) for r, f in zip(transition['after'], frames)], iv, 3)
    replacement = follow(transition['after'], previous, 3)
    layout, offer, answer = (bytes.fromhex(r['plain']) for r in transition['after'])
    changed_port = offer[:32] + be(5902, 2) + offer[34:]
    expected = {
        'layout': [layout], 'ports': [offer], 'both': [layout, offer],
        'differentLayout': [bytes.fromhex(geometry['records']['smaller'][0]['plain'])],
        'differentPort': [changed_port], 'answer': [answer],
    }
    replies = transition['wakeReplies']
    check(set(replies), set(expected), 'wake reply cases')
    for name, messages in expected.items():
        check(len(replies[name]), len(messages), name)
        follow([dict(plain=p.hex(), frame=f) for p, f in zip(messages, replies[name])], replacement, 6)
    messages = cursor_messages()
    check(set(cursor['cases']), set(messages), 'cursor scenarios')
    for name, plain in messages.items():
        frames = cursor['cases'][name]
        check(len(frames), len(plain), name)
        follow([dict(plain=p.hex(), frame=f) for p, f in zip(plain, frames)], replacement, 6)
    for variant in transition['rejected'].values():
        follow([variant], previous, 3)
    layouts = geometry['records']
    check({trial['records'] for trial in geometry['cases'].values()}, set(layouts), 'geometry coverage')
    for name, records in layouts.items():
        follow(records, previous, 3)
        if len(records) >= 3:
            check([r['plain'] for r in records[-2:]], [r['plain'] for r in transition['after'][1:]],
                  'replacement negotiation for ' + name)
    # The active replacement uses the More Space layout on the second
    # connection. Its record chain differs from Balanced's shutdown replies.
    # A subsequent cursor proves the receiver consumed the complete chain.
    cursor_update = messages['cursorLive'][0]
    active = transition['liveOfferReplies']
    expected_live = {
        'repeat': [offer, offer, cursor_update],
        'layoutAndRepeat': [bytes.fromhex(layouts['larger'][0]['plain']), offer, cursor_update],
        'differentPort': [changed_port], 'differentBody': [offer[:-1] + bytes([offer[-1] ^ 1])],
        'answer': [answer],
    }
    check(set(active), set(expected_live), 'live offer cases')
    current = bytes.fromhex(layouts['larger'][-1]['frame'])[-16:]
    for name, messages in expected_live.items():
        check(len(active[name]), len(messages), name)
        follow([dict(plain=p.hex(), frame=f) for p, f in zip(messages, active[name])], current, 6)
    for name, size in [('smaller', (1024, 640)), ('larger', (1440, 900)), ('repeated', (1024, 640))]:
        width, height = size
        body = bytes.fromhex(layouts[name][0]['plain'])[18:]
        check(body[2:10], b''.join(be(n, 2) for n in (width, height, 2 * width, 2 * height)), name)
        check(body[40:56], b''.join(be(n, 2) for n in (0, 0, height, width, 0, 0, 2 * height, 2 * width)),
              name + ' rectangles')
    check(layouts['repeated'][0]['plain'], layouts['repeated'][1]['plain'], 'repeated virtual layout')


def verify_media(example, packets):
    material = bytes.fromhex(example['publicTestMaterial'])
    check(len(material), 46, 'master and salt length')
    master, salt = material[:32], int.from_bytes(material[32:], 'big')

    def derive(label, count):
        seed = (salt << 16) ^ (label << 64)
        return aes(master, be(seed, 16) + be(seed + 1, 16))[:count]

    for kind in ['video', 'feedback']:
        feedback = kind == 'feedback'
        base = 3 if feedback else 0
        key = derive(base, 32)
        auth = derive(base + 1, 20)
        offset = int.from_bytes(derive(base + 2, 14), 'big') << 16

        def verify(packet, index, alternate=False, clear=False):
            plain = bytes.fromhex(packet['plain'])
            size = 8 if feedback else 12
            header, body = plain[:size], plain[size:]
            source = int.from_bytes(header[-4:], 'big')
            check(source == example['ssrc'], not alternate, 'source')
            if not feedback:
                check(header[2:4], be(index & 65535, 2), 'sequence')
            iv = be(offset ^ (source << 64) ^ (index << 16), 16)
            wire = header + (body if clear else aes(key, body, iv, 'ctr'))
            if feedback:
                wire += be(index if clear else index | (1 << 31), 4)
            signed = wire if feedback else wire + be(index >> 16, 4)
            tag = hmac.new(auth, signed, hashlib.sha1).digest()[:10]
            check((wire + tag).hex(), packet['protected'], kind)

        verify(example[kind], 1 if feedback else 9)
        for index, packet in packets[kind].items():
            verify(packet, int(index))
        verify(packets['another' + kind.title() + 'Source'], 1 if feedback else 65535, alternate=True)
        if feedback:
            verify(packets['unencryptedFeedback'], 1, clear=True)


def verify_viewer_input(profile):
    """Reconstruct the public synthetic viewer batches without the Swift serializer."""
    x, y = profile['position']
    check([x, y], [2559, 1599], 'last backing pixel')
    check(profile['capacity'], 512, 'viewer queue capacity')
    option, command, function = profile['option'], profile['command'], profile['function']
    check([option, command, function], [0xffe9, 0xffeb, 0xffca], 'viewer key symbols')

    def pointer(apple_mask):
        return bytes((5, apple_mask)) + be(x, 2) + be(y, 2)

    def key(symbol, down):
        return bytes((4, down, 0, 0)) + be(symbol, 4)

    pair = key(function, 1) + key(function, 0)
    chord = key(option, 1) + key(command, 1) + pair + key(command, 0) + key(option, 0)
    records = [pointer(0), pointer(2) + pointer(0), pointer(4) + pointer(0), chord,
               pair, key(option, 1), pointer(1), pointer(0) + key(option, 0), pair,
               pointer(8), pointer(0), pointer(16), pointer(0)]
    check(profile['records'], [record.hex() for record in records], 'protected viewer input')


def verify_adaptive_feedback(qa, timestamp):
    """Calculate expectations for the hosted two-picture exchange."""
    profile = qa['adaptiveFeedback']
    check(profile['receiverFlags'], 1, 'one 60 fps display with the Mac drawing the cursor')
    check(profile['maximumKbps'], 60_000_000 // 1000 + 1, 'bandwidth cap plus stable bit')
    # Low precision echo is the middle two bytes of the synthetic RTP timestamp.
    for label, tick in [('firstEcho', timestamp), ('secondEcho', timestamp + 3000)]:
        check(profile[label], (tick >> 8) & 0xffff, label)
    check(profile['cases'], {
        'adaptiveClean': dict(missing=0, swapFirstTwo=False),
        'adaptiveLoss': dict(missing=3, swapFirstTwo=False),
        'adaptiveReorder': dict(missing=0, swapFirstTwo=True),
    }, 'video delivery trials')
    for name in profile['cases']:
        check(qa['coordinator']['cases'][name],
              dict(logins=1, children=1, direct=1, standard=0, ready=1), name)


def verify_reconnect(qa):
    cases = qa['virtualReconnect']
    for name, preset, width, height in [('protectedLargerText', 1, 2048, 1280),
                                        ('protectedLandscape', 4, 2048, 1280),
                                        ('protectedPortrait', 5, 1600, 2560),
                                        ('protectedMoreSpace', 3, 2880, 1800)]:
        trial = cases[name]
        layout = bytes.fromhex(qa['geometryHandoff']['records'][trial['records']][0]['plain'])
        check(struct.unpack_from('>HH', layout, 24), (width, height), 'reconnect layout')
        click = b''.join(struct.pack('>BBHH', 5, mask, width - 1, height - 1) for mask in [1, 0])
        check((trial['preset'], trial['cornerClick']), (preset, click.hex()), 'reconnect corner click')


def verify_gestures(qa, example):
    gestures = qa['viewerGestures']
    manifest = json.loads((FIXTURES / 'manifest.json').read_bytes())
    entry, = (f for f in manifest['fixtures'] if f['path'] == 'direct-screen-sharing-v1.json')
    standard = json.loads((FIXTURES / entry['path']).read_bytes())
    verify(json.dumps(standard, sort_keys=True, ensure_ascii=False, separators=(',', ':')).encode(),
           entry['canonicalSHA256'], 'Standard fixture')
    x, y = gestures['anchor']
    pointer = dict(press=(1, x, y), release=(0, x, y), move=(0, x + 3, y + 2), wheelDown=(16, x, y))
    check(gestures['pointer'], {k: struct.pack('>BBHH', 5, *v).hex() for k, v in pointer.items()},
          'drag and release')

    base = bytes.fromhex(qa['afterLogin']['noProtectedOffer']['reply'])
    check(int.from_bytes(base[28:32], 'big'), len(base) - 32, 'ServerInit field length')
    check(base[40], 0, 'base command bitmap')
    for field, enabled in [('scrollServer', [23]), ('encryptedServer', [16, 23])]:
        server = bytearray(base)
        for command in enabled:
            server[38 + command // 8] |= 128 >> (command % 8)
        check(gestures[field], server.hex(), field)

    def encrypted(block):
        return b'\x10\x00' + aes(bytes.fromhex(example['stream']), block)

    chord = bytes.fromhex(qa['viewerInput']['records'][3])
    blocks = [b'\xff' + chord[i+1:i+2] + chord[i+4:i+8] + bytes(10) for i in range(0, len(chord), 8)]
    move = encrypted(bytes(10) + bytes([255, 0]) + be(x, 2) + be(y, 2))
    check(gestures['command16'], dict(encryptedMove=move.hex(),
          encryptedChord=b''.join(map(encrypted, blocks)).hex()), 'command 16')

    def rounded(value):
        return math.floor(value + .5) if value >= 0 else math.ceil(value - .5)

    names = {name for records in gestures['cases'].values() for name in records}
    expected = names - set(pointer) - {'functionPair'} - set(gestures['command16'])
    samples = {s['name']: s for s in standard['nativeScrollCases'] if s['valid'] and s['name'] in expected}
    check(set(samples), expected, 'referenced scroll samples')
    for sample in samples.values():
        check([sample['x'], sample['y']], [x, y], 'scroll anchor')
        dx, dy = sample['dx'], sample['dy']
        wire = struct.pack('>BBHHHhhhiiiiiiIIIIHH', 23, 0, 54, 1, 11, 0, 0, 0,
                           rounded(dx * 65536), rounded(dy * 65536), 0, rounded(dx), rounded(dy), 0,
                           sample['phase'], 0, 1, 2, x, y)
        check(wire.hex(), sample['hex'], sample['name'])
    for case, records in gestures['cases'].items():
        active = False
        for name in records:
            if name not in samples:
                check(active, False, case)
                continue
            phase = samples[name]['phase']
            check(active, phase != 1, case)
            active = phase != 4
        check(active, False, case)


def verify_initial_setup(qa):
    check(qa['initialProtection'], struct.pack('>HHHHI', 0x1200, 1, 1, 1, 1).hex(), 'full protection request')
    bitmap = bytearray(32)
    for message in (0, 2, 3, 20, 21, 30, 31, 32, 34, 35, 73):
        bitmap[message // 8] |= 128 >> (message % 8)
    viewer = struct.pack('>HHH7I', 0x2100, 62, 1, 2, 6, 2, 0, 26, 3, 1) + bitmap
    check(qa['initialViewer'], viewer.hex(), 'initial viewer information')
    check(qa['initialUpdate'], struct.pack('>HH', 0x0a00, 1).hex(), 'initial update request')


if __name__ == '__main__':
    fixture = profile()
    verify_control(fixture['controlExample'], fixture['controlEpochs'])
    qa = fixture['iosTransportQA']
    verify_initial_setup(qa)
    check(qa['afterLogin']['mediaBeforeProtection']['reply'],
          qa['afterLogin']['noProtectedOffer']['reply'] + fixture['controlEpochs']['first']['payload'],
          'video setup before protected control')
    verify_viewer_input(qa['viewerInput'])
    verify_adaptive_feedback(qa, fixture['videoDelivery']['timestamp'])
    verify_reconnect(qa)
    verify_gestures(qa, fixture['controlExample'])
    verify_transition(fixture['controlExample'], fixture['controlEpochs'], qa['displayTransition'],
                      qa['geometryHandoff'], qa['viewerCursor'])
    verify_media(fixture['knownAnswer'], fixture['authenticatedMedia'])
    print('Verified indexed control, display transition, adaptive feedback, alternate sizes, viewer input, gestures, cursor, SRTP and SRTCP examples.')
