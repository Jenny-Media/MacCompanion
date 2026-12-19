set -eu
xcrun swiftc -swift-version 5 -O -target arm64-apple-macos26.0 -module-cache-path "$S/modules" "$A/Target.swift" -o "$S/target"
sha=$(shasum -a 256 "$S/target"|cut -c1-64)
bash "$G/guest.sh" 'set -eu;test "$(stat -f%Su /dev/console)" = resizeqa; umask 077; mktemp -d /private/tmp/desktop-pressure.XXXXXXXX' >"$S/guest-dir"
dir=$(cat "$S/guest-dir")
[[ "$dir" =~ ^/private/tmp/desktop-pressure\.[a-zA-Z0-9]+$ ]]
bash "$G/guest.sh" "set -eu;cd $dir;umask 077;cat > target; echo '$sha  target' | shasum -a 256 -c -;chmod 700 target;dd if=/dev/zero of=sample bs=65536 count=16 2>/dev/null" <"$S/target"
