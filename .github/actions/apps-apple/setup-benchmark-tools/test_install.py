from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
from zipfile import ZipFile
import json
import unittest

from install import FILES, install


class InstallTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.lock = self.root / 'lock.json'
        self.asset = self.root / 'source.zip'
        self.pack(FILES)

    def pack(self, files):
        with ZipFile(self.asset, 'w') as z:
            for name in files:
                z.writestr(name, 'answer = 42')
        self.lock.write_text(json.dumps(dict(version='27.2.0', sha256=sha256(self.asset.read_bytes()).hexdigest())))

    def download(self, args, check):
        self.assertTrue(check)
        self.assertTrue(args[-1].endswith('/27.2.0/vx-apple-benchmark-tools-27.2.0.zip'))
        Path(args[-2]).write_bytes(self.asset.read_bytes())

    def test_cache_and_repair(self):
        with patch('install.subprocess.run', side_effect=self.download) as fetch:
            tools = install(self.lock, self.root)
            (tools / FILES[0]).write_text('modified')
            self.assertEqual(install(self.lock, self.root), tools)
            self.assertEqual((tools / FILES[0]).read_text(), 'answer = 42')
            self.assertEqual(fetch.call_count, 1)
            next(tools.glob('*.zip')).write_bytes(b'corrupt')
            install(self.lock, self.root)
            self.assertEqual(fetch.call_count, 2)

    def test_bad_digest(self):
        self.asset.write_bytes(b'corrupt')
        with patch('install.subprocess.run', side_effect=self.download):
            with self.assertRaisesRegex(ValueError, 'Checksum'):
                install(self.lock, self.root)

    def test_unexpected_file(self):
        self.pack((*FILES, '../escape'))
        with patch('install.subprocess.run', side_effect=self.download):
            with self.assertRaisesRegex(ValueError, 'contents'):
                install(self.lock, self.root)
