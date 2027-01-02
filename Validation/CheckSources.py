"""Portable consistency checks. Standard library only."""
import ast
import json
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
from collections import Counter

root = Path(__file__).resolve().parents[1]
def read(name):
    return (root / name).read_text()

def plist(name):
    return plistlib.loads((root / name).read_bytes())

for folder in ('Shared', 'KokoroVoice', 'KokoroVoiceExtension'):
    for f in (root / folder).iterdir():
        if f.suffix in ('.entitlements','.plist'):
            plistlib.loads(f.read_bytes())

component = plist('KokoroVoiceExtension/Info.plist')['NSExtension']['NSExtensionAttributes']['AudioComponents'][0]
constants = read('Shared/Constants.swift')
for key, value in [('type','ausp'),('manufacturer','KOKO'),('subtype','kokr')]:
    assert component[key] == value and ('let '+key+': String = "'+value+'"') in constants
assert plist('KokoroVoiceExtension/KokoroVoiceExtension-unsigned.entitlements') == {'com.apple.security.app-sandbox':True}
ids = re.findall(r'"([ab][fm]_\w+)"', next(x for x in constants.splitlines() if 'let packagedVoiceIds' in x))
definitions = re.findall(r'VoiceDefinition\(id: "([^"]+)", name: "[^"]+", language: "([^"]+)"',constants)
assert len(ids) == len(set(ids)) == 18 and 'bm_daniel' in ids
assert Counter(lang for v,lang in definitions if v in ids) == {'en-US':14,'en-GB':4}
for project in ('project.yml','project-unsigned.yml'):
    spec = read(project)
    assert 'SWIFT_OBJC_BRIDGING_HEADER: RenderCore/include/KVRenderCore.h' in spec
    assert 'path: RenderCore' in spec and 'PRODUCT_BUNDLE_IDENTIFIER: com.kokorovoice.app.extension' in spec
assert 'name: "KVRenderCore"' in read('Package.swift')
for test in (root/'Tests').iterdir():
    if test.is_dir():
        assert 'path: "Tests/' + test.name + '"' in read('Package.swift')
build = read('scripts/build-release.sh')
for block in re.findall(r"<<'PYTHON'\n(.*?)\nPYTHON", build, re.S):
    ast.parse(block)
model = re.search(r'^MODEL_HASH="([a-f0-9]{64})"',build,re.M).group(1)
assert model in read('scripts/download-models.sh')
with tempfile.TemporaryDirectory() as tmp:
    # Run only the manifest creation block, never the build or download.
    script = build[build.index('{\n    printf', build.index('# Bind checks')):build.index('(cd "$EXT_RES" && shasum')]
    subprocess.run(['/bin/bash','-euc',script], env={
        'PATH':'/usr/bin:/bin','MODEL_HASH':model,'DIST_DIR':tmp,
        'SCRIPT_DIR':str(root/'scripts')}, check=True)
    lines = (Path(tmp)/'Models.sha256').read_text().splitlines()
    assert len(lines)==19 and lines[0]==model+'  kokoro-v1_0.safetensors'
    assert {line.split()[1] for line in lines[1:]} == {'voices/'+i+'.safetensors' for i in ids}
    assert len({line.split()[0] for line in lines})==19

engine = read('LocalPackages/kokoro-ios/Sources/KokoroSwift/TTSEngine/KokoroTTS.swift')
assert 'inputIds.count <= Swift.min(tokenLimit, Constants.maxTokenCount)' in engine
limit = int(re.search(r'let maxTokenCount = (\d+)',engine).group(1))
config = json.loads(read('LocalPackages/kokoro-ios/Resources/config.json'))
assert limit==510 and config['plbert']['max_position_embeddings']==limit+2
assert [n<=limit for n in [509,510,511]] == [True,True,False]
assert 'guard !inputIds.isEmpty' in engine
assert config['max_dur'] == 50
assert 'predictedDurations.asArray(Int32.self)' in engine
assert 'DurationAlignment.build(counts, rows: batchSize)' in engine
assert 'indices[frame].item()' not in engine
assert 'if includeTimestamps, let tokenArray' in engine
assert 'includeTimestamps: false' in read('Shared/KokoroEngine.swift')
assert 'CFBundleShortVersionString 1.0.2' in build and '1.0.2-$BUILD-$REVISION' in build
assert (root / 'LocalPackages/kokoro-ios/Sources/KokoroSwift/TTSEngine/DurationAlignment.swift').is_file()
assert 'let sampleRate: Double = 24000' in constants
print('Source contracts, token limits, alignment path, sandbox and 18-voice manifest passed')
