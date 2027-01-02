"""Exercise the actual transaction with isolated temporary apps and fake macOS services."""
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
original = (root / 'scripts/install.sh').read_text()
ids = re.findall(r'^[a-f0-9]{64} ([ab][fm]_[a-z]+)$',
                 (root / 'scripts/download-models.sh').read_text(), re.M)
assert len(set(ids)) == len(ids) == 18
stub = r'''
ROOT="$HOME/Applications"
id() { echo 501; }
uname() { echo arm64; }
sw_vers() { echo 15.0; }
df() { echo 'fake 0 0 5000000'; }
pgrep() { return 1; }
sleep() { echo "$1" >> "$HOME/polls"; }
xattr() { return 0; }
open() { touch "$HOME/opened"; }
codesign() {
    if [[ "$CASE" == "integrity" && "${!#}" == "$APP" && -e "$APP/new" ]]; then return 1; fi
    test -d "${!#}"
}
bundle_stub() {
    case "$3" in
        *appex/*) echo com.kokorovoice.app.extension;;
        *) echo com.kokorovoice.app;;
    esac
}
ditto() {
    if [[ "$1" == -c ]]; then
        (cd "$(dirname "$5")" && zip -qr "$6" KokoroVoice.app)
    elif [[ "$1" == -x ]]; then
        unzip -q "$3" -d "$4"
    else
        cp -R "$1" "$2"
    fi
}
pluginkit() {
    case "$1" in
        -a) echo add >> "$HOME/actions";;
        -r) echo remove >> "$HOME/actions"; if [[ "$CASE" == missing ]]; then return 1; fi;;
        -m)
            test -f "$HOME/opened" || return 1
            case "$CASE" in
                stderr) echo "Path = $APP/$REL" >&2;;
                pending) echo '(0 plug-ins)';;
                suffix) echo "Path = $APP/$REL.old";;
                transient) if [ ! -e "$HOME/polls" ]; then return 1; fi; echo "Path = $APP/$REL";;
                late) if [ -f "$HOME/polls" ] && grep -q '^5$' "$HOME/polls"; then echo "Path = $APP/$REL"; fi;;
                *) echo "     Path  =  $APP/$REL";;
            esac;;
    esac
}
mv() {
    if [[ "$CASE" == movefail && "$1" == */New.app ]]; then return 1; fi
    command mv "$@"
    if [[ "$CASE" == seal && "$1" == */New.app ]]; then echo mismatch > "$2/Contents/_CodeSignature/CodeResources"; fi
    if [[ "$CASE" == interrupted && "$2" == */Previous.backup ]]; then kill -TERM "$$"; fi
}
'''
assert original.count('ROOT=/Applications') == 1
script = original.replace('ROOT=/Applications',stub).replace('/usr/libexec/PlistBuddy','bundle_stub')
assert 'ROOT=/Applications' not in script and 'ROOT="$HOME/Applications"' in script

def scenario(case):
    with tempfile.TemporaryDirectory(prefix='kv transaction ') as tmp:
        home = Path(tmp)
        (home / 'Desktop').mkdir()
        (home / 'Applications').mkdir()
        launcher = home / 'Install KokoroVoice.command'
        launcher.write_text(script)
        app = home / 'KokoroVoice.app'
        target = home / 'Applications' / app.name
        ext = app / 'Contents/PlugIns/KokoroVoiceExtension.appex/Contents'
        res = ext / 'Resources'
        (res / 'voices').mkdir(parents=True)
        for binary in (app / 'Contents/MacOS/KokoroVoice', ext / 'MacOS/KokoroVoiceExtension'):
            binary.parent.mkdir()
            binary.write_text('new')
            binary.chmod(0o755)
        for contents in (app / 'Contents', ext):
            (contents / 'Info.plist').write_text('test')
            (contents / '_CodeSignature').mkdir()
            (contents / '_CodeSignature/CodeResources').write_text('resource seal')
        (app / 'new').touch()
        with (home / 'Models.sha256').open('w') as manifest:
            for name in ['kokoro-v1_0'] + ['voices/' + v for v in ids]:
                path = res / (name + '.safetensors')
                path.write_text(name)
                print(hashlib.sha256(path.read_bytes()).hexdigest(), path.relative_to(res),
                      sep='  ', file=manifest)
        if case != 'clean':
            shutil.copytree(app, target)
            (target / 'new').rename(target / 'old')
            (target / 'Contents/MacOS/KokoroVoice').write_text('old')
        if case == 'tamper':
            (res / 'voices/af_alloy.safetensors').write_text('changed')
        if case == 'locked':
            (target.parent / '.KokoroVoice-install.lock').mkdir()

        def run(mode, expected, answer='y'):
            result = subprocess.run(['/bin/bash', str(launcher)] + mode, input=answer+'\n',
                                    capture_output=True, text=True, timeout=10,
                                    env={'HOME':str(home),'CASE':case,'PATH':'/usr/bin:/bin'})
            assert (result.returncode != 0 if expected == 'nonzero' else result.returncode == expected), (case, result.returncode, result.stdout, result.stderr)
        failures = ('tamper','movefail','integrity','locked','seal')
        expected = 1 if case in failures else 143 if case == 'interrupted' else 2 if case in ('pending','suffix','stderr') else 0
        run([], expected, 'n' if case == 'decline' else 'y')
        if case in failures + ('interrupted','decline'):
            assert (target / 'old').exists(), case
        else:
            assert (target / 'new').exists() and (home / 'opened').exists(), case
            if case == 'restorefail':
                damaged = home / 'broken.zip'
                damaged.write_bytes(b'invalid zip')
                run(['--restore', str(damaged)], 'nonzero')
                assert (target / 'new').exists()
            if case == 'upgrade':
                saved = next((home / 'Desktop').glob('*/KokoroVoice.zip'))
                run(['--check'], 0)
                run(['--uninstall'], 0)
                assert not target.exists()
                run(['--restore', str(saved)], 0)
                assert (target / 'old').exists()
        if case != 'locked':
            assert not (target.parent / '.KokoroVoice-install.lock').exists()
        print(case, 'passed')

for case in ('clean','upgrade','late','pending','suffix','transient','missing','tamper',
             'movefail','integrity','interrupted','locked','decline','seal','stderr','restorefail'):
    scenario(case)
