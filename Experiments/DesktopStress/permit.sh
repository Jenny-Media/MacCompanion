#!/bin/bash
# Run only for a manual preflight with the isolated viewer in the foreground.
set -eu
umask 077
D=$(cd "$1" && pwd -P)
A=$(cd "$(dirname "$0")" && pwd -P)
dest=$(python3 -B - "$A" "$D" <<'PY'
import sys
sys.path.insert(0,sys.argv[1])
from lab import Lab
lab=Lab(sys.argv[2])
lab.check_device()
print(lab.settings["udid"])
PY
)
cd "$D"
python3 - "$A" <<'PY'
import json,sys
from pathlib import Path
a=Path(sys.argv[1])
project=Path(Path('product').read_text().strip()).parent/'project.json'
team=json.loads(project.read_bytes())['targets']['MacCompanionIOS']['settings']['base']['DEVELOPMENT_TEAM']
name='MCSwitchQAUI'
target=dict(type='bundle.ui-testing',platform='iOS',sources=[dict(path=str(a/'Permission.swift'))],
            settings=dict(base=dict(PRODUCT_BUNDLE_IDENTIFIER='dev.maccompanion.physicalqa.prompt255',
                                    GENERATE_INFOPLIST_FILE='YES',DEVELOPMENT_TEAM=team,CODE_SIGN_STYLE='Automatic',
                                    CODE_SIGN_IDENTITY='Apple Development',SWIFT_VERSION='6.0')))
scheme=dict(build=dict(targets={name:'test'}),test=dict(targets=[name]))
spec=dict(name=name,options=dict(deploymentTarget={'iOS':'18.0'}),targets={name:target},schemes={name:scheme})
Path('prompt.json').write_text(json.dumps(spec))
PY
xcodegen generate --spec prompt.json > gen.log
name=$(mktemp -d "$D/permission.XXXXXXXX")
xcodebuild test -project MCSwitchQAUI.xcodeproj -scheme MCSwitchQAUI \
  -destination "platform=iOS,id=$dest" -destination-timeout 20 \
  -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1 \
  -maximum-concurrent-test-device-destinations 1 -derivedDataPath "$D/UI-Build" \
  -resultBundlePath "$name/permission.xcresult" -collect-test-diagnostics never \
  -disableAutomaticPackageResolution -only-testing:MCSwitchQAUI/LocalPrompt/testGuestNetwork \
  > "$name/test.log" 2>&1
grep -E 'QAPrompt|TEST SUCCEEDED' "$name/test.log" | tail -3
