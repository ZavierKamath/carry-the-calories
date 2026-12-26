#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export PATH="$HOME/.local/opt/swift-6.4.3/usr/bin:/usr/lib/swift/usr/bin:$HOME/.local/bin:$PATH"
umask 077
read -r CTC_HOST CTC_TEAM < <(python - <<'PY'
from pathlib import Path
import ipaddress, json, re
settings = json.loads((Path.home()/'.local/state/carry-gcp/iphone.json').read_text())
ip = ipaddress.ip_address(settings['host'])
if ip not in ipaddress.ip_network('100.64.0.0/10') or not re.fullmatch('[A-Z0-9]{10}', settings['team']):
    raise SystemExit('Expected a Tailscale IPv4 address and Apple team ID')
print(ip, settings['team'])
PY
)
export CTC_HOST
python - <<'PY'
from pathlib import Path
import base64,os,subprocess
token=subprocess.check_output(['secret-tool','lookup','service','carry-the-calories','account','phone']).decode().strip()
ip=os.environ['CTC_HOST']
assert len(token)==64
def asset(name):return base64.b64encode(Path(name).read_bytes()).decode()
Path('Sources/Carry/Local.swift').write_text(f'''import Foundation
enum Local {{
    static let host = "http://{ip}:3107"
    static let token = "{token}"
    static let gram = Data(base64Encoded:"{asset('Gram.png')}")!
    static let gramDark = Data(base64Encoded:"{asset('GramDark.png')}")!
    static let sample = Data(base64Encoded:"{asset('Sample.m4a')}")!
}}
''')
PY
xtool dev build --configuration release </dev/null
# xtool's default run signs before App Shortcuts training. Package the compiler's
# const values first, using the installed identifier (including xtool's team prefix).
app=xtool/Carry.app
python - <<'PY'
import os, plistlib, shutil
from pathlib import Path
path = Path('xtool/Carry.app/Info.plist')
info = plistlib.loads(path.read_bytes())
for font in info['UIAppFonts']:
    shutil.copyfile(Path('Fonts') / font, path.parent / font)
info['NSAppTransportSecurity']['NSExceptionDomains'] = {
    os.environ['CTC_HOST']: {'NSExceptionAllowsInsecureHTTPLoads': True}
}
path.write_bytes(plistlib.dumps(info))
PY
sdk="$HOME/.cache/xtool/darwin-iPhoneOS27.1.xtoolsdk"
python "$HOME/Code/omarchy-apple-dev/tools/appintentsmeta.py" \
  --module-name Carry --output "$app" --xcode-version 27A9275 \
  --bundle-identifier "XTL-${CTC_TEAM}.com.zavierkamath.CarryCalories" \
  --ssu-resources "$sdk.SiriSSUKitModel" \
  --const-values .build/out/Intermediates.noindex/Carry.build/Release-iphoneos/Carry-t.build/Objects-normal/arm64/*.swiftconstvalues
python check-shortcuts.py
if [[ ${1:-build} == run ]]; then
  # xtool before 1.26 signs through a server that rejects saved logins (xtool-org/xtool#525).
  signer="$HOME/.local/lib/xtool-1.26.0/squashfs-root/AppRun"
  [[ -x $signer ]] || signer=xtool
  "$signer" install --usb "$app" </dev/null
fi
