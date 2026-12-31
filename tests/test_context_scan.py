"""Проверка CLI на синтетических проектах и журналах."""
import json
import subprocess
import tempfile
import unittest
from pathlib import Path

CLI = Path(__file__).resolve().parents[1] / 'bin/context-scan'


class Scan(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.projects = self.root / 'projects'
        self.projects.mkdir()

    def scan(self, *args):
        result = subprocess.run([CLI, self.projects, *args], check=True,
                                capture_output=True, text=True, cwd=self.root)
        self.assertNotIn('SECRET', result.stdout + result.stderr)
        return json.loads(result.stdout)

    def test_fleet(self):
        sizes = [83080, 57630, 38463, 27730, 32768, 32767] + list(range(100, 150))
        for i, size in enumerate(sizes):
            folder = self.projects / f'p {i}'
            folder.mkdir()
            (folder / 'AGENTS.md').write_bytes(b'x' * size)
        (self.projects / 'p 0/CLAUDE.md').write_text('SECRET' * 6000)
        (self.projects / 'CLAUDE.md').symlink_to(self.projects / 'p 0/CLAUDE.md')
        report = self.scan()
        rows = report['files']
        self.assertEqual(len(rows), 57)
        self.assertFalse(report['origins'])
        self.assertEqual([r['lost_bytes'] for r in rows if r['lost_bytes']],
                         [50312, 24862, 5695])
        self.assertEqual([r['estimated_tokens'] for r in rows],
                         sorted([(min(n, 32768)+3)//4 for n in sizes] + [9000], reverse=True))
        self.assertEqual(rows[0]['path'], 'p 0/CLAUDE.md')

    def test_chain(self):
        child = self.projects / 'sub'
        child.mkdir()
        (self.projects / 'AGENTS.md').write_bytes(b'x' * 32000)
        (child / 'AGENTS.override.md').write_text('я' * 500)
        (child / 'AGENTS.md').write_text('ignored')
        self.assertEqual(self.scan()['files'][1], dict(path='sub/AGENTS.override.md',
                         bytes=1000, lost_bytes=232, estimated_tokens=96))
        self.assertEqual(self.scan('--limit', '32000')['files'][1]['lost_bytes'], 1000)
        (child / '.git').mkdir()
        self.assertEqual(self.scan()['files'][1]['lost_bytes'], 0)

    def test_blank_override_shadows_agents_without_spending_budget(self):
        (self.projects / '.git').mkdir()
        (self.projects / 'AGENTS.md').write_bytes(b'X' * 38463)
        sub = self.projects / 'sub'
        sub.mkdir()
        (sub / 'AGENTS.md').write_bytes(b'Y' * 1000)
        self.assertEqual([row['lost_bytes'] for row in self.scan()['files']], [5695, 1000])
        for blank in ('', ' \t\n', '\u3000'):
            with self.subTest(blank=blank):
                (self.projects / 'AGENTS.override.md').write_text(blank)
                self.assertEqual(self.scan('--limit', '1000')['files'], [
                    dict(path='sub/AGENTS.md', bytes=1000, lost_bytes=0, estimated_tokens=250)])

    def test_rollouts(self):
        logs = self.root / 'logs'
        logs.mkdir()
        def event(kind, **data):
            return json.dumps(dict(type=kind, payload=data))

        def usage(tokens):
            return event('event_msg', type='token_count', info=dict(
                last_token_usage=dict(input_tokens=tokens, cached_input_tokens=0)))

        for i, origin in enumerate(['codex-tui', 'Claude Code', 'codex-tui']):
            blocks = ['# AGENTS.md instructions for /x\n<INSTRUCTIONS>SECRET</INSTRUCTIONS>',
                      '<environment_context>env</environment_context>', 'ping']
            if i == 1:
                blocks.append('<recommended_plugins>abc</recommended_plugins>')
            lines = [event('session_meta', originator=origin, base_instructions=dict(text='ABCD')),
                     event('response_item', type='message', role='user',
                           content=[dict(type='input_text', text=b) for b in blocks]),
                     event('event_msg', type='token_count', info=None), usage(100+i),
                     usage(9000)]
            (logs / f'rollout-{i}.jsonl').write_text('\n'.join(lines))
        # Если счётчик первого хода пропущен, второй не должен его заменять.
        (logs / 'rollout-late.jsonl').write_text('\n'.join(lines[:3] + [
            event('event_msg', type='task_complete'), usage(9999)]))
        (logs / 'rollout-bad.jsonl').write_text('SECRET')
        (logs / 'rollout-empty.jsonl').write_text('')
        (logs / 'rollout-link.jsonl').symlink_to(logs / 'rollout-0.jsonl')
        self.assertFalse(self.scan()['origins'])
        report = self.scan('--rollouts', logs)
        self.assertEqual(report['skipped_rollouts'], 3)
        tui = report['origins']['codex-tui']
        self.assertEqual(tui['median_input_tokens'], 101)
        self.assertEqual(len(tui['sessions']), 2)
        first = tui['sessions'][0]
        self.assertEqual(first['chars'], dict(base=4, agents=len(blocks[0]),
                         environment=len(blocks[1]), other=4))
        self.assertEqual(first['unattributed_estimate'], 100 - (sum(first['chars'].values())+3)//4)
        self.assertEqual(first['cached_input_tokens'], 0)
        self.assertIn('recommended_plugins', report['origins']['Claude Code']['sessions'][0]['chars'])


if __name__ == '__main__':
    unittest.main()
