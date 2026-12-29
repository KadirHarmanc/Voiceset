#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "Swift testlerini Apple işlemcili bir Mac’te arm64 kabuğuyla çalıştır." >&2
    exit 1
fi
if ! command -v node >/dev/null || ! node -e 'process.exit(Number(process.versions.node.split(".")[0]) < 22 ? 1 : 0)'; then
    echo "Testler için Node.js 22 veya üstü gerekiyor." >&2
    exit 1
fi

mkdir -p build/Modules build/tests
flags=(-parse-as-library -swift-version 5 -module-cache-path "$PWD/build/Modules" -target arm64-apple-macosx26.0)
for module in AppDiscovery PlayerVolume AppGain; do
    swiftc "${flags[@]}" "$module.swift" "tests/${module}Test.swift" -o "build/tests/${module}Test"
    "build/tests/${module}Test"
done
swiftc "${flags[@]}" PanelGeometry.swift tests/PanelTest.swift -o build/tests/PanelTest
build/tests/PanelTest
swiftc "${flags[@]}" Identity.swift PanelGeometry.swift Mixer.swift AppAudio.swift AppDiscovery.swift PlayerVolume.swift AppGain.swift OutputVolume.swift Link.swift tests/MixerTest.swift -o build/tests/MixerTest
build/tests/MixerTest
swiftc "${flags[@]}" Identity.swift tests/IdentityTest.swift -o build/tests/IdentityTest
expected="$(node -e '
    const path = require("node:fs").realpathSync("Chrome");
    const digest = require("node:crypto").createHash("sha256").update(path).digest("hex");
    console.log([...digest.slice(0,32)].map(c => "abcdefghijklmnop"[parseInt(c,16)]).join(""));
')"
build/tests/IdentityTest "$PWD/Chrome" "$expected"
node --test tests/*.test.cjs
