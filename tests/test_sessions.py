import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

CLI = Path(__file__).resolve().parents[1] / 'src/cli'
sys.path.insert(0, str(CLI))
from sessions import LocalSessions, CLAUDE, DSH, external_task
from monitor import read_dsh_tasks, snapshot


class SessionTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.now = int(time.time())
        self.at = self.now - 50
        self.reader = LocalSessions(self.root, self.root, self.root)
        self.config = self.root / 'session-sources.json'
        self.config.write_text(json.dumps([CLAUDE, DSH]))
        self.claude = self.root / 'projects/example/abc.jsonl'
        self.dsh = self.root / 'sessions/example/session-123/session.v4.jsonl'
        for f in (self.dsh, self.claude):
            f.parent.mkdir(parents=True)

    def write(self, path, *events):
        with path.open('a') as f:
            for event in events:
                f.write(json.dumps(event) + '\n')

    def event(self, kind, **data):
        self.at += 1
        return dict(type=kind, time=self.at * 1000, data=data)

    def msg(self, kind, content, stop_reason=None):
        self.at += 1
        return dict(type=kind, timestamp=self.at, message=dict(content=content, stop_reason=stop_reason))

    def read(self, *reported):
        self.now += 3
        return self.reader.merge(reported, self.now)

    def test_opt_in_and_removal(self):
        self.config.unlink()
        self.write(self.claude, self.msg('user', '测试'))
        self.assertFalse(self.read())
        self.config.write_text('["Claude Code"]')
        self.assertEqual(self.read()[0]['title'], '测试')
        self.config.write_text('[]')
        self.assertEqual(self.read(), [])
        self.assertEqual(self.reader.cache, {})

    def test_claude_partial_line_private_blocks_tool_and_resume(self):
        self.write(self.claude, self.msg('user', '原题'), dict(type='ai-title', aiTitle='标题'),
                   self.msg('assistant', [dict(type='thinking', text='private'),
                                          dict(type='tool_use', name='AskUserQuestion', input='private')]))
        t, = self.read()
        self.assertEqual((t['title'], t['status']), ('标题', 'waiting'))
        self.assertNotIn('private', json.dumps(t))
        hook = dict(t, status='running', updated=self.at + .1)
        self.assertEqual(self.read(hook)[0]['status'], 'waiting')
        later = dict(hook, started=self.at + 1, updated=self.at + 1)
        self.assertEqual(self.read(later)[0]['status'], 'running')
        with self.claude.open('a') as f:
            f.write(json.dumps(self.msg('user', [dict(type='tool_result', content='private')])))
        self.assertEqual(self.read()[0]['status'], 'waiting')
        with self.claude.open('a') as f:
            f.write('\n')
        self.assertEqual(self.read()[0]['status'], 'running')
        self.write(self.claude, self.msg('assistant', [dict(type='text', text='完成')], 'end_turn'))
        t, = self.read()
        self.assertEqual((t['status'], t['detail'], t['finished']), ('done', '完成', self.at))
        self.write(self.claude, self.msg('user', '下一轮'))
        t, = self.read()
        self.assertEqual((t['status'], t['started'], t['detail']), ('running', self.at, ''))

    def test_hook_priority_and_interrupt(self):
        self.write(self.claude, self.msg('user', '首轮'))
        hook = dict(self.read()[0], status='waiting', stage='等待授权', updated=self.at + .1)
        self.assertEqual(self.read(hook)[0]['stage'], '等待授权')
        self.write(self.claude, self.msg('user', '[Request interrupted by user]'))
        t, = self.read(dict(hook, status='done', updated=self.at + 1))
        self.assertEqual(t['status'], 'interrupted')

    def test_skip_probes_sidechains_and_stale_files(self):
        self.write(self.claude, self.msg('user', '/usage'), dict(self.msg('user', 'agent'), isSidechain=True))
        self.write(self.dsh, dict(type='session', delegationDepth=1), self.event('turn/start'))
        self.assertFalse(self.read())
        self.write(self.claude, self.msg('user', '测试旧会话'))
        os.utime(self.claude, (self.now - 90000,) * 2)
        self.assertFalse(self.read())

    def test_dsh_turn_boundaries_override_estimate(self):
        self.write(self.dsh, dict(type='session', id='session-123'), self.event('turn/start', turn=1),
                   self.event('session/title', title='任务'),
                   self.event('tool/call', name='bash', arguments='private'),
                   self.event('approval/asked', id='request'))
        t, = self.read()
        self.assertEqual((t['status'], t['stage'], t['id']), ('waiting', '等待授权', '123'))
        self.assertNotIn('private', str(t))
        self.write(self.dsh, self.event('approval/decided'), self.event('turn/end', turn=2, reason={'kind':'completed'}))
        self.assertEqual(self.read()[0]['status'], 'running')
        self.write(self.dsh, self.event('turn/end', turn=1, reason={'kind':'aborted'}))
        result, = self.read(dict(t, status='running', updated=self.now))
        self.assertEqual((result['status'], result['finished']), ('interrupted', self.at))
        self.write(self.dsh, self.event('turn/start', turn=3), self.event('turn/end', turn=3, reason={'kind':'error'}))
        self.assertEqual(self.read()[0]['status'], 'error')

    def test_zstd_frame_append(self):
        if not self.reader.zstd:
            self.skipTest('optional zstd not installed')
        path = self.dsh.with_suffix('.jsonl.zstd')
        for e, expected in [(self.event('turn/start'), 'running'),
                            (self.event('turn/end', reason={'kind':'completed'}), 'done')]:
            data = subprocess.check_output([self.reader.zstd, '-cq'], input=(json.dumps(e)+'\n').encode())
            with path.open('ab') as f:
                f.write(data)
            self.assertEqual(self.read()[0]['status'], expected)

    def test_damaged_rows_do_not_poison_other_tasks(self):
        export = self.root / 'dsh-small-screen-status/sessions-export.json'
        export.parent.mkdir()
        row = dict(source=DSH, id='a', sessionId='session-a', title=None, status='done',
                   updated=self.now * 1000, progress=float('nan'), detail={})
        export.write_text(json.dumps(dict(heartbeat=self.now * 1000, tasks=[
            None, [], {}, dict(row, status=[]), row, dict(row, updated=0)])))
        t, = read_dsh_tasks(self.now, self.root)
        self.assertEqual((t['updated'], t['finished'], t['title']), (self.now, self.now, DSH))
        self.assertEqual(t['progress'], None)
        self.assertEqual(len(snapshot([t,t], self.now)['display_tasks']), 1)
        self.assertIsNone(external_task({'id': 'x', 'source': CLAUDE, 'status': 'running'}))
        json.dumps(t, allow_nan=False)


if __name__ == '__main__':
    unittest.main()
