#!/usr/bin/env python3
"""Compile the native bounded builder against the sole indexed wire vectors."""
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
manifest = json.loads((ROOT / 'spec/fixtures/manifest.json').read_text())
entry = next(row for row in manifest['fixtures'] if row['path'] == 'ios-dynamic-resolution-prototype-v1.json')
fixture = json.loads((ROOT / 'spec/fixtures' / entry['path']).read_text())
canonical = json.dumps(fixture, ensure_ascii=False, sort_keys=True, separators=(',', ':'), allow_nan=False).encode()
assert hashlib.sha256(canonical).hexdigest() == entry['canonicalSHA256']
checks = []
native = fixture['headlessDesktop']
raw = ','.join(str(x) for x in bytes.fromhex(native['bodyHex']))
prior = ','.join(str(x) for x in bytes.fromhex(native['sameSizeVirtualBodyHex']))
combined = ','.join(str(x) for x in bytes.fromhex(native['combinedBodyHex']))
checks.extend([
    f'uint8_t native[]={{{raw}}}; CompanionVNCDisplayLayout headless;',
    'assert(CompanionVNCDecodeDisplayLayout(native,sizeof(native),&headless));',
    f'assert(headless.width=={native["pixelWidth"]} && headless.height=={native["pixelHeight"]});',
    'assert(CompanionVNCIsHeadlessDesktop(native,sizeof(native)));',
    f'uint8_t combined[]={{{combined}}};',
    'assert(CompanionVNCBE32(combined+14)==5 && CompanionVNCIsHeadlessDesktop(combined,sizeof(combined)));',
    'for (int flags=0;flags<16;flags++) { combined[17]=(uint8_t)flags;'
    ' assert(CompanionVNCIsHeadlessDesktop(combined,sizeof(combined))==(flags==1 || flags==5)); }',
    f'uint8_t prior[]={{{prior}}}; CompanionVNCDisplayLayout virtualLayout;',
    'assert(CompanionVNCDecodeDisplayLayout(prior,sizeof(prior),&virtualLayout));',
    'assert(!CompanionVNCIsHeadlessDesktop(prior,sizeof(prior)));',
    'assert(CompanionVNCBE32(prior+14)==1 && CompanionVNCBE16(prior+2)*2==headless.width && CompanionVNCBE16(prior+4)*2==headless.height);',
    'prior[17]=5; assert(!CompanionVNCIsHeadlessDesktop(prior,sizeof(prior)));',
    'assert(virtualLayout.width==headless.width && virtualLayout.height==headless.height && virtualLayout.count==1);',
    'assert(!memcmp(virtualLayout.displays,headless.displays,sizeof(CompanionVNCDisplay)));',
    'for(size_t n=0;n<sizeof(native);n++) assert(!CompanionVNCIsHeadlessDesktop(native,n));',
    'assert(!CompanionVNCIsHeadlessDesktop(native,sizeof(native)+1));',
    'assert(!CompanionVNCIsHeadlessDesktop(NULL,sizeof(native)));',
    'for(size_t i=0;i<sizeof(native);i++) { if ((i>=10 && i<14) || (i>=20 && i<40) || i>=56) continue;'
    ' native[i]^=8; assert(!CompanionVNCIsHeadlessDesktop(native,sizeof(native))); native[i]^=8; }',
])
for row in fixture['layoutCases']:
    raw = ','.join(str(x) for x in bytes.fromhex(row['bodyHex']))
    checks.append(f'{{ uint8_t other[]={{{raw}}}; assert(!CompanionVNCIsHeadlessDesktop(other,sizeof(other))); }}')
for row in fixture['packetCases'] + fixture['landscapePresets']:
    expected = ','.join(str(x) for x in bytes.fromhex(row['hex']))
    w, h = row['points']
    checks.append(f'{{ uint8_t e[]={{{expected}}}; assert(CompanionVNCDesktopDisplayPacket((CompanionVNCDesktopSize){{{w},{h}}},p,sizeof(p))); assert(!memcmp(p,e,sizeof(e))); }}')
    if 'id' in row:
        checks.append(f'assert(CompanionVNCDesktopSizeForPreset({row["id"]},&s) && s.width=={w} && s.height=={h} && s.width>s.height);')
for w, h in fixture['invalidPacketSizes']:
    checks.append(f'assert(!CompanionVNCDesktopDisplayPacket((CompanionVNCDesktopSize){{(uint16_t){w},(uint16_t){h}}},p,sizeof(p)));')
for row in fixture['viewportCases']:
    w, h = row['viewport']
    size = row['points']
    checks.append(f'assert(CompanionVNCDesktopSizeForViewport({w},{h},&s)=={str(size is not None).lower()});')
    if size:
        checks.append(f'assert(s.width=={size[0]} && s.height=={size[1]});')
for row in fixture['deviceSizeCases']:
    preset = row['preset']
    native_width, native_height = row['nativePixels']
    size = row['points']
    checks.append(f'assert(CompanionVNCDesktopSizeForDevice({preset},{native_width},{native_height},&s)=={str(size is not None).lower()});')
    if size:
        width, height = size
        expected = ','.join(str(value) for value in bytes.fromhex(row['hex']))
        checks.append(f'assert(s.width=={width} && s.height=={height});')
        checks.append(f'{{ uint8_t e[]={{{expected}}}; assert(CompanionVNCDesktopDisplayPacket(s,p,sizeof(p))); assert(!memcmp(p,e,sizeof(e))); }}')
        checks.append(f'assert(CompanionVNCDesktopSizeMatches({width*2},{height*2},{width*2},{height*2},true));')
        checks.append(f'assert(!CompanionVNCDesktopSizeMatches({height*2},{width*2},{width*2},{height*2},true));')
for row in fixture['selectionPackets']:
    expected = ','.join(str(x) for x in bytes.fromhex(row['hex']))
    checks.append(f'{{ uint8_t e[]={{{expected}}}; CompanionVNCDesktopSelectionPacket({row["id"]},p); assert(!memcmp(p,e,sizeof(e))); }}')
catalogue = fixture['selectedCatalogueLayouts']
expected = ','.join(str(x) for x in bytes.fromhex(catalogue['catalogueHex']))
checks.append(f'uint8_t catalogueBytes[]={{{expected}}}; CompanionVNCDisplayLayout catalogue; assert(CompanionVNCDecodeDisplayLayout(catalogueBytes,sizeof(catalogueBytes),&catalogue));')
for row in catalogue['cases']:
    raw = ','.join(str(x) for x in bytes.fromhex(row['bodyHex']))
    accepted = str(row['accepted']).lower()
    check = f'{{ uint8_t b[]={{{raw}}}; CompanionVNCDisplayLayout result={{0}}, original=result; assert(CompanionVNCDecodeSelectedDisplayLayout(b,sizeof(b),{row["requestedID"]},&catalogue,&result)=={accepted});'
    if row['accepted']:
        dimensions = catalogue['externalStreamPixels' if row['requestedID'] == 5 else 'internalStreamPixels']
        check += f' assert(result.count==1 && result.displays[0].id=={row["requestedID"]} && result.displays[0].x==0 && result.displays[0].y==0 && result.width=={dimensions[0]} && result.height=={dimensions[1]});'
        check += ' (void)original; assert(!CompanionVNCDecodeSelectedDisplayLayout(b,sizeof(b),0,&catalogue,&result)); assert(!CompanionVNCDecodeSelectedDisplayLayout(b,sizeof(b),999,&catalogue,&result)); assert(!CompanionVNCDecodeSelectedDisplayLayout(b,sizeof(b),5,NULL,&result));'
        check += ' for(size_t length=0;length<sizeof(b);length++) { CompanionVNCDisplayLayout untouched={0}, result=untouched; assert(!CompanionVNCDecodeSelectedDisplayLayout(b,length,5,&catalogue,&result)); assert(!memcmp(&result,&untouched,sizeof(result))); }'
        check += ' assert(!CompanionVNCDecodeSelectedDisplayLayout(b,(size_t)UINT16_MAX+1,5,&catalogue,&result));'
        # A selected catalogue is not an ordinary all-display canvas.
        check += ' assert(!CompanionVNCDecodeDisplayLayout(b,sizeof(b),&result));'
    else:
        check += ' assert(!memcmp(&result,&original,sizeof(result)));'
    checks.append(check + ' }')
for row in fixture['baselineRefreshPolicy']['cases']:
    expected = 2 if row['expired'] else 1 if row['retry'] else 0
    checks.append(f'assert(CompanionVNCBaselineRefreshAction({row["elapsed"]},{row["lastRequestAge"]},{row["lastProgressAge"]},{row["retries"]},false)=={expected});')
for row in fixture['displayLayoutDeadlineCases']:
    checks.append(f'assert(CompanionVNCDesktopLayoutTimedOut({row["elapsed"]},{str(row["exactLayout"]).lower()})=={str(row["timedOut"]).lower()});')
for row in fixture['virtualLayoutDeadlineCases']:
    checks.append(f'assert(CompanionVNCVirtualLayoutTimedOut({row["elapsed"]},{str(row["exactLayout"]).lower()})=={str(row["timedOut"]).lower()});')
for row in fixture['virtualFirstImageDeadlineCases']:
    expired = str(row['timedOut']).lower()
    checks.append(f'assert(CompanionVNCVirtualImageTimedOut({row["elapsed"]},{row["lastProgressAge"]})=={expired});')
    checks.append(f'assert((CompanionVNCBaselineRefreshAction({row["elapsed"]},1,{row["lastProgressAge"]},0,true)==CompanionVNCBaselineExpired)=={expired});')
rotated = fixture['rotatedVirtualPresetLayout']
requested_width, requested_height = rotated['requestedPixels']
layout_body = ','.join(str(x) for x in bytes.fromhex(rotated['bodyHex']))
checks.extend([
    f'uint8_t rotatedBytes[]={{{layout_body}}}; CompanionVNCDisplayLayout rotatedLayout;',
    'assert(CompanionVNCDecodeDisplayLayout(rotatedBytes, sizeof(rotatedBytes), &rotatedLayout));',
    f'assert(rotatedLayout.count == 1 && rotatedLayout.width == {rotated["pixelWidth"]} && rotatedLayout.height == {rotated["pixelHeight"]});',
    f'assert(CompanionVNCVirtualSizeMatches(rotatedLayout.width, rotatedLayout.height, {requested_width}, {requested_height}));',
    f'assert(!CompanionVNCVirtualSizeMatches(rotatedLayout.width, rotatedLayout.height - 1, {requested_width}, {requested_height}));',
])
source = '\n'.join(['#include <assert.h>', '#include "CompanionVNCDesktopSize.h"',
    'int main(void){ uint8_t p[196]; CompanionVNCDesktopSize s;', *checks,
    'assert(!CompanionVNCDesktopSizeForPreset(0,&s)); assert(!CompanionVNCDesktopSizeForPreset(4,&s));',
    'CompanionVNCDesktopSize portrait = {660,1188}, revised = {660,1264}, landscape = {1264,624}, moreSpace = {1440,900};',
    'assert(CompanionVNCDesktopFallback(4,3,landscape,moreSpace)==3); assert(CompanionVNCDesktopFallback(5,4,portrait,landscape)==4);',
    'assert(CompanionVNCDesktopFallback(5,5,revised,portrait)==5); assert(CompanionVNCDesktopFallback(5,5,portrait,portrait)==2);',
    'assert(CompanionVNCDesktopFallback(4,0,landscape,(CompanionVNCDesktopSize){0})==2);',
    'assert(CompanionVNCDesktopFallback(5,4,portrait,(CompanionVNCDesktopSize){0})==2);',
    'assert(CompanionVNCDesktopFallback(3,2,moreSpace,landscape)==0);',
    'assert(CompanionVNCDesktopLayoutTimedOut(NAN,true)); assert(CompanionVNCDesktopLayoutTimedOut(INFINITY,false)); assert(!CompanionVNCDesktopSizeForViewport(NAN,400,&s)); assert(!CompanionVNCDesktopSizeForViewport(INFINITY,400,&s)); return 0; }'])
with tempfile.TemporaryDirectory(prefix='maccompanion-desktop-size-') as tmp:
    folder = Path(tmp)
    (folder / 'wire.c').write_text(source)
    subprocess.run(['xcrun', 'clang', '-std=c11', '-Wall', '-Wextra', '-Werror', '-I', str(ROOT / 'Native/VNC'), str(folder / 'wire.c'), '-o', str(folder / 'wire')], check=True)
    subprocess.run([str(folder / 'wire')], check=True)
print('Native desktop-size presets, golden packets, selected-catalogue responses and resource bounds passed')
