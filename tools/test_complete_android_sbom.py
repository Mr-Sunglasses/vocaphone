import hashlib
import io
import json
import unittest
import zipfile
from pathlib import Path

from complete_android_sbom import complete


class InventoryTests(unittest.TestCase):
    def test_native_hashes_scope_and_unmapped_files(self):
        apk = io.BytesIO()
        with zipfile.ZipFile(apk, 'w') as archive:
            archive.writestr('lib/arm64-v8a/libwhisper.so', b'test-library')
            archive.writestr('lib/arm64-v8a/libother.so', b'other-library')
            archive.writestr('assets/not-a-model.txt', b'not-native')
        bom = {'metadata': {'component': {'bom-ref': 'app'}}, 'components': [],
               'dependencies': [{'ref': 'app', 'dependsOn': []}]}
        result = complete(bom, apk, {}, 'a' * 40)
        components = {item['name']: item for item in result['components']}
        self.assertEqual(len(components), 2)
        whisper = components['lib/arm64-v8a/libwhisper.so']
        self.assertEqual(whisper['hashes'][0]['content'], hashlib.sha256(b'test-library').hexdigest())
        self.assertEqual(whisper['version'], 'a' * 40)
        self.assertEqual(len(result['dependencies'][0]['dependsOn']), 2)
        self.assertIn('not independently mapped', components['lib/arm64-v8a/libother.so']['properties'][0]['value'])

    def test_our_code_and_a_library_in_one_binary(self):
        native = json.loads((Path(__file__).parent / 'native-dependencies.json').read_text())
        apk = io.BytesIO()
        with zipfile.ZipFile(apk, 'w') as archive:
            archive.writestr('lib/arm64-v8a/libonnxruntime.so', b'theirs')
            archive.writestr('lib/arm64-v8a/libvocaphone_tinyasr.so', b'both')
        bom = {'metadata': {'component': {'bom-ref': 'app'}}, 'components': [],
               'dependencies': [{'ref': 'app', 'dependsOn': []}]}
        theirs, both = complete(bom, apk, native, 'a' * 40)['components']
        self.assertEqual(theirs['licenses'], [{'license': {'id': 'MIT'}}])
        self.assertEqual(both['licenses'], [{'expression': 'AGPL-3.0-only AND Apache-2.0'}])
        self.assertEqual(len(theirs['externalReferences']), 1)
        self.assertRegex(both['externalReferences'][1]['url'], r'/tinyasr/tree/[0-9a-f]{40}$')


if __name__ == '__main__':
    unittest.main()
