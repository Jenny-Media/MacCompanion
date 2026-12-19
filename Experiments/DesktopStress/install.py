"""Install only the standalone QA build on the configured physical test device."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import subprocess

from lab import BUNDLE, Lab, require


def validate(product):
    product = product.resolve(strict=True)
    folder = product.parent
    require(product.name=='Mac Companion Video QA.app', 'Not an isolated QA app')
    info = plistlib.loads((product/'Info.plist').read_bytes())
    require(info['CFBundleIdentifier']==BUNDLE and info['CFBundleDisplayName']=='MC Switch QA',
            'Incorrect QA bundle')
    report=json.loads((folder/'report.json').read_bytes())
    require(report['isolatedStress'] and not report['releaseAdmitted'] and report['sdk']=='iphoneos',
            'Not a stress build')
    binary=product/info['CFBundleExecutable']
    require(hashlib.sha256(binary.read_bytes()).hexdigest()==report['binarySHA256'],'Binary changed')
    hashes=json.loads((folder/'stress-inputs.json').read_bytes())
    for name in ('Phone.swift','Marker.m','build.py'):
        require(hashlib.sha256(Path(__file__).with_name(name).read_bytes()).hexdigest()==hashes[name],
                'Rebuild the QA app from current sources')
    subprocess.run(['codesign','--verify','--deep','--strict',str(product)],check=True)
    return product


def build_identity(lab):
    product = Path((lab.root/'product').read_text().strip()).resolve(strict=True)
    require(product.is_relative_to(lab.root), 'Expected product in private lab folder')
    validate(product)
    report = json.loads((product.parent/'report.json').read_bytes())
    keys = ('binarySHA256', 'transportPackageSHA256')
    require(all(re.fullmatch('[0-9a-f]{64}', report.get(k) or '') for k in keys), 'missing-build-identity')
    return {k: report[k] for k in keys}


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('lab',type=Path)
    parser.add_argument('product',type=Path)
    args=parser.parse_args()
    lab=Lab(args.lab)
    app=validate(args.product)
    require(app.is_relative_to(lab.root),'Expected product in private lab folder')
    lab.check_device()
    lab.route(lab.settings['phone'])
    lab.usb('device','install','app','--device',lab.dest,str(app),seconds=90,check=True)
    (lab.root/'product').write_text(str(app))
    print('Installed the dedicated MC Switch QA build.')
