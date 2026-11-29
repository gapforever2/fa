import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile

SCRIPT = Path(__file__).resolve().parents[2] / '.github/workflows/scripts/python/gaf_candidate.py'
spec = importlib.util.spec_from_file_location('gaf_candidate', SCRIPT)
candidate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(candidate)


class CandidateTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.repo = self.base / 'repo'
        self.repo.mkdir()
        self.git('init', '-q')
        self.git('config', 'user.email', 'candidate-test@example.invalid')
        self.git('config', 'user.name', 'Candidate test')
        for name, text in [('lua/version.lua', 'return 1\n'), ('units/test/test.bp', 'UnitBlueprint {}\n'),
                           ('lua/GameColors.lua', '''GameColors = {
PlayerColors = {'ff112233','ff445566'},
ArmyColors = {'ff112233','ff445566'},
PlayerColorAccess = {[1]='public',[2]='admin'},
LobbyColorOrder = {1}, WarmColdMapping = {1},
}'''),
                           ('lua/readme.md', 'Development instructions')]:
            path = self.repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
        self.git('add', '.')
        self.git('commit', '-qm', 'fixture')
        self.sha = self.git('rev-parse', 'HEAD').strip()

    def git(self, *args):
        return subprocess.check_output(['git', '-C', str(self.repo), *args], text=True)

    def build(self, name='output', channel='fafbeta', roots='lua,units'):
        return candidate.build(self.repo, self.sha, channel, roots, self.base / name)

    def test_committed_files_only_and_correct_channel_layout(self):
        (self.repo / 'lua/version.lua').write_text('Uncommitted change')
        (self.repo / 'lua/private.lua').write_text('Untracked private data')
        result = self.build()
        self.assertEqual(self.sha, result['sourceCommit'])
        with zipfile.ZipFile(self.base / 'output/lua.nx4') as archive:
            self.assertEqual(['lua/GameColors.lua', 'lua/version.lua'], archive.namelist())
            self.assertEqual(b'return 1\n', archive.read('lua/version.lua'))
            self.assertLess(archive.infolist()[0].extract_version, 45)
        self.assertEqual(['lua.nx2', 'units.nx2'], [p['name'] for p in self.build('main', 'faf')['archives']])
        palette = json.loads((self.base / 'output/game-colors-fafbeta.json').read_text())
        self.assertEqual('#112233', palette['colors'][0]['color'])

    def test_reproducible_bytes_and_hashes_independent_of_input_order(self):
        first = self.build('one')
        second = self.build('two', roots='units,lua')
        self.assertEqual(first, second)
        for item in first['archives']:
            self.assertEqual((self.base / 'one' / item['name']).read_bytes(), (self.base / 'two' / item['name']).read_bytes())
        self.assertEqual(first, json.loads((self.base / 'one/candidate.json').read_text()))

    def test_new_commit_changes_candidate_and_reviewed_output_cannot_be_overwritten(self):
        first = self.build()
        with self.assertRaises(FileExistsError):
            self.build()
        (self.repo / 'lua/version.lua').write_text('return 2\n')
        self.git('commit', '-qam', 'changed')
        self.sha = self.git('rev-parse', 'HEAD').strip()
        self.assertNotEqual(first['candidateId'], self.build('new')['candidateId'])

    def test_rejects_arbitrary_paths_channels_revision_options_and_missing_roots(self):
        for roots in ['../lua', 'lua,lua', 'lua,../etc', '', 'scripts', 'lua,env']:
            with self.assertRaises(ValueError):
                self.build(roots=roots)
        with self.assertRaises(ValueError):
            self.build(channel='other-server')
        with self.assertRaises(ValueError):
            candidate.build(self.repo, '--help', 'fafbeta', 'lua', self.base / 'bad')

    def test_rejects_symlinks_and_native_payloads_from_git_tree(self):
        oid = self.git('rev-parse', 'HEAD:lua/version.lua').strip()
        self.git('update-index', '--add', '--cacheinfo', '120000,' + oid + ',lua/link.lua')
        self.git('commit', '-qm', 'link fixture')
        self.sha = self.git('rev-parse', 'HEAD').strip()
        with self.assertRaises(ValueError):
            self.build()
        self.git('rm', '--cached', 'lua/link.lua')
        (self.repo / 'lua/untrusted.exe').write_bytes(b'fake native')
        self.git('add', 'lua/untrusted.exe')
        self.git('commit', '-qm', 'native fixture')
        self.sha = self.git('rev-parse', 'HEAD').strip()
        with self.assertRaises(ValueError):
            self.build()


if __name__ == '__main__':
    unittest.main()
