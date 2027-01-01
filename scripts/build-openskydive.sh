#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
root="${0:A:h:h}"
stage="${1:A}"
[[ -n "$stage" && -d "$stage" ]] || { print -u2 'Supply an existing build directory'; exit 2; }
pin=d99bb19c91e6330543008ebdd460dd4dec854264
cd "$stage"
if [[ ! -d sky/.git ]]; then
    git init -q sky
    git -C sky fetch -q --depth=1 https://github.com/caoxing9/openskydive.git "$pin"
fi
git -C sky cat-file -e "$pin^{commit}"
mkdir -p scoped
git -C sky archive "$pin" Package.swift LICENSE Sources | tar -x -C scoped
cmp scoped/LICENSE "$root/Extras/OpenSkydive/LICENSE.txt"
cd scoped
target=Sources/openskydive
cp "$root/Extras/OpenSkydive/YaoScope.swift" "$target/"
cp "$root/Sources/SkyWindow.swift" "$target/"
# Retain the upstream name matching and ranking, with a single explicit AX
# root. Never enumerate the front app, its menus, or the target's siblings.
sed -i '' '/^enum Finder {/,/^}/ {
    s/includeMenus: Bool = false)/includeMenus: Bool = false, window: AXUIElement? = nil)/
    s/guard let pid = AX.frontmost?.processIdentifier else/guard let window else/
    /let app = AX.application(pid)/d
    /var roots = AX.windows(app)/,/^        }$/c\
        let roots = [window]
}' "$target/AXTree.swift"
grep -q 'let roots = \[window\]' "$target/AXTree.swift"
if sed -n '/^enum Finder {/,/^}/p' "$target/AXTree.swift" | grep -Eq 'AX.frontmost|AX.windows|AX.focusedWindow'; then exit 1; fi
sed -i '' -e 's/Toolbox.instructions/Toolbox.summary/' -e 's/toolbox.definitions/toolbox.limitedDefinitions/' -e 's/toolbox.call(name, args)/toolbox.scopedCall(name, args)/' "$target/Server.swift"
grep -q 'toolbox.scopedCall' "$target/Server.swift"
grep -q 'toolbox.limitedDefinitions' "$target/Server.swift"
swift build -c release --product openskydive
cp .build/release/openskydive "$stage/openskydive"
