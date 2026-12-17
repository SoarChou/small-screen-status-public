"""Opt-in local session readers. Never publish tool arguments, results or reasoning."""
import datetime
import json
import os
from pathlib import Path
import shutil
import subprocess

DSH = 'DSH'
CLAUDE = 'Claude Code'
ACTIVE = {'running', 'waiting'}
STAGES = {'running': '处理中', 'waiting': '等待你的操作', 'done': '本轮完成',
          'interrupted': '已中断', 'error': '执行失败', 'unknown': '状态待确认'}


def seconds(value, fallback=0):
    if isinstance(value, str):
        try:
            value = datetime.datetime.fromisoformat(value.replace('Z', '+00:00')).timestamp()
        except (ValueError, OverflowError, OSError):
            return fallback
    if type(value) not in (int, float) or not 0 < value < 10**14:
        return fallback
    return value / 1000 if value >= 10**11 else value


def clean(value, limit=512):
    return ' '.join(value.split())[:limit] if isinstance(value, str) else ''


def external_task(row):
    """Isolate bad producer records before they reach Swift's snapshot decoder."""
    if not isinstance(row, dict):
        return
    source, status = row.get('source'), row.get('status')
    if source not in (DSH, CLAUDE, '脚本') or not isinstance(status, str) or status not in STAGES:
        return
    sid = clean(row.get('sessionId') or row.get('session_id'), 129)
    if len(sid) > 128:
        return
    tid = clean(row.get('id')) or sid
    updated = seconds(row.get('updated'))
    if not tid or '/' in tid or not updated or (source == DSH and not sid):
        return
    progress = row.get('progress')
    if type(progress) not in (int, float) or not 0 <= progress <= 100:
        progress = None
    task = dict(id=tid, source=source, status=status, title=clean(row.get('title')) or source,
                stage=clean(row.get('stage'), 100) or STAGES[status],
                updated=updated, started=min(seconds(row.get('started'), updated), updated),
                finished=None if status in ACTIVE else seconds(row.get('finished'), updated),
                detail=clean(row.get('detail'), 4000), progress=progress)
    if source == DSH:
        task['sessionId'] = sid
    if source == CLAUDE and isinstance(row.get('transcript'), str):
        task['transcript'] = row['transcript']
    if source == '脚本' and isinstance(row.get('artifacts'), list):
        task['artifacts'] = [x for x in row['artifacts'] if isinstance(x, str) and x.startswith('/')]
    return task


def public_text(content):
    if isinstance(content, str):
        return clean(content, 400)
    if isinstance(content, list):
        return clean(' '.join(clean(x.get('text')) for x in content
                              if isinstance(x, dict) and x.get('type') == 'text'), 400)
    return ''


def tool_stage(name):
    name = clean(name).lower().split('__')[-1]
    if name in ('askuserquestion', 'ask_user_question', 'exitplanmode', 'request_user_input'):
        return 'waiting', '等待你的操作'
    if name in ('read', 'grep', 'glob', 'read_file', 'ls'):
        return 'running', '读取文件'
    if name in ('write', 'edit', 'multiedit', 'apply_patch', 'write_file'):
        return 'running', '修改文件'
    if name in ('webfetch', 'websearch', 'web_search'):
        return 'running', '查找资料'
    return 'running', '执行工具'


class Session:
    def __init__(self, source, path):
        self.source, self.path = source, path
        self.sid = path.stem if source == CLAUDE else path.parent.name
        self.title = self.custom = self.first = ''
        self.task = None
        self.offset = 0
        self.identity = None
        self.skip = False
        self.turn = None
        self.partial = b''

    def update(self, at, status, stage='', start=False):
        if not at:
            return
        if start or self.task is None:
            self.task = dict(started=at, detail='')
        self.task.update(updated=at, status=status, stage=stage or STAGES[status],
                         finished=None if status in ACTIVE else at)

    def prompt(self, text):
        if text and not text.startswith(('<', '/', '[Request interrupted')) and not self.first:
            self.first = text[:80]

    def claude(self, event):
        kind = event.get('type')
        if event.get('isSidechain') or event.get('isMeta'):
            return
        if kind == 'ai-title':
            self.title = clean(event.get('aiTitle')) or self.title
        elif kind == 'custom-title':
            self.custom = clean(event.get('customTitle'))
        at = seconds(event.get('timestamp'))
        if not at or kind not in ('user', 'assistant'):
            return
        msg = event.get('message')
        if not isinstance(msg, dict):
            return
        content = msg.get('content')
        text = public_text(content)
        blocks = [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []
        if kind == 'user':
            if any(b.get('type') == 'tool_result' for b in blocks):
                if self.task:
                    self.update(at, 'running', '思考中')
            elif text.startswith('[Request interrupted'):
                if self.task:
                    self.update(at, 'interrupted')
            elif text and not text.startswith(('<', '/')):
                self.prompt(text)
                self.update(at, 'running', '思考中', start=True)
            return
        if not self.task:
            return
        tool = next((b for b in reversed(blocks) if b.get('type') == 'tool_use'), None)
        reason = msg.get('stop_reason')
        if event.get('isApiErrorMessage') or reason in ('error', 'refusal'):
            self.update(at, 'error')
        elif tool:
            self.update(at, *tool_stage(tool.get('name')))
        elif reason in ('end_turn', 'stop_sequence'):
            self.update(at, 'done')
        elif reason == 'max_tokens':
            self.update(at, 'interrupted')
        else:
            self.update(at, 'running', '思考中')
        if text and not text.startswith('<') and not event.get('isApiErrorMessage'):
            self.task['detail'] = text

    def dsh(self, event):
        kind, data = event.get('type'), event.get('data') or {}
        if kind == 'session':
            self.skip = bool(event.get('delegationDepth'))
            self.sid = clean(event.get('id')) or self.sid
        if self.skip or not isinstance(data, dict):
            return
        at = seconds(event.get('time'))
        if kind == 'session/title':
            self.title = clean(data.get('title')) or self.title
        elif kind == 'user/message':
            if (data.get('source') or {}).get('kind') == 'user':
                self.prompt(public_text(data.get('content')))
        elif kind == 'turn/start' and at:
            self.turn = data.get('turn')
            self.update(at, 'running', '思考中', start=True)
        elif self.task and at and self.task['status'] in ACTIVE:
            if data.get('turn', self.turn) != self.turn:
                return
            if kind == 'turn/end':
                reason = data.get('reason')
                reason = reason.get('kind') if isinstance(reason, dict) else reason
                self.update(at, {'completed': 'done', 'error': 'error', 'aborted': 'interrupted',
                                 'cancelled': 'interrupted'}.get(reason, 'unknown'))
            elif kind == 'approval/asked':
                self.update(at, 'waiting', '等待授权')
            elif kind == 'tool/call':
                self.update(at, *tool_stage(data.get('name')))
            elif kind in ('tool/result', 'approval/decided', 'step/start'):
                self.update(at, 'running', '思考中')
            elif kind == 'assistant/message':
                text = public_text((data.get('message') or {}).get('content'))
                if text:
                    self.task['detail'] = text
                self.update(at, 'running', '整理结果')

    def consume(self, stream):
        consumed = 0
        for line in stream:
            consumed += len(line)
            if self.partial:
                line = self.partial + line
                self.partial = b''
            if not line.endswith(b'\n'):
                self.partial = line
                break
            if len(line) > 4 * 1024 * 1024:
                continue
            try:
                event = json.loads(line)
                if isinstance(event, dict):
                    (self.dsh if self.source == DSH else self.claude)(event)
                    if self.skip:
                        break
            except (ValueError, TypeError, AttributeError, RecursionError):
                continue
        return consumed

    def poll(self, stat, zstd):
        identity = (stat.st_ino, stat.st_size, stat.st_mtime_ns)
        if identity == self.identity:
            return
        compressed = self.path.suffix == '.zstd'
        if self.identity and (stat.st_ino != self.identity[0] or stat.st_size <= self.identity[1]):
            self.__init__(self.source, self.path)
        if self.skip:
            return
        with self.path.open('rb') as f:
            f.seek(self.offset)
            if compressed:
                if not zstd:
                    return
                # DSH appends independent zstd frames. Retry an incomplete frame
                # on the next append without advancing past its first byte.
                before = self.partial
                with subprocess.Popen([zstd, '-dcq'], stdin=f, stdout=subprocess.PIPE,
                                      stderr=subprocess.DEVNULL) as proc:
                    self.consume(proc.stdout)
                    proc.stdout.close()
                    if proc.wait() == 0:
                        self.offset = f.tell()
                    else:
                        self.partial = before
            else:
                self.offset += self.consume(f)
        self.identity = identity

    def result(self):
        if not self.task or self.skip:
            return
        row = dict(self.task, source=self.source, title=self.custom or self.title or self.first or self.source,
                   id=self.sid, progress=None, transcript=str(self.path))
        if self.source == DSH:
            row.update(id=self.sid.removeprefix('session-'), sessionId=self.sid)
        return row


class LocalSessions:
    def __init__(self, root, claude_home=None, dsh_home=None):
        self.root = root
        self.homes = {CLAUDE: Path(claude_home or os.environ.get('CLAUDE_CONFIG_DIR', Path.home() / '.claude')),
                      DSH: Path(dsh_home or os.environ.get('DSH_HOME', Path.home() / '.dsh'))}
        self.zstd = shutil.which('zstd', path='/opt/homebrew/bin:/usr/local/bin:/usr/bin')
        self.cache = {}
        self.next_scan = 0
        self.info = {}

    def scan(self, now):
        if now < self.next_scan:
            return
        self.next_scan = now + 2
        keep = {}
        self.info = {}
        try:
            enabled = json.loads((self.root / 'session-sources.json').read_text())
        except (OSError, ValueError, RecursionError):
            enabled = []
        for source, pattern in [(CLAUDE, 'projects/*/*.jsonl'), (DSH, 'sessions/*/session-*/session.*jsonl*')]:
            if not isinstance(enabled, list) or source not in enabled:
                continue
            self.info[source] = '近一天无日志'
            for path in self.homes[source].glob(pattern):
                try:
                    stat = path.stat()
                    if now - stat.st_mtime > 86400 or path.is_symlink() or not path.is_file():
                        continue
                    if source == CLAUDE and ('claude-probe' in path.parent.name or path.stem.startswith('agent-')):
                        continue
                    if path.suffix not in ('.jsonl', '.zstd'):
                        continue
                    if path.suffix == '.zstd' and not self.zstd:
                        self.info[source] = '缺少 zstd，使用插件上报'
                        continue
                    session = self.cache.get(path) or Session(source, path)
                    session.poll(stat, self.zstd)
                    keep[path] = session
                    if session.task and self.info[source] == '近一天无日志':
                        self.info[source] = '已读取会话日志'
                except OSError:
                    self.info[source] = '部分日志不可读'
        self.cache = keep

    def merge(self, reported, now):
        self.scan(now)
        tasks = {}
        for row in reported:
            key = (row['source'], row.get('sessionId') or row['id'])
            if key not in tasks or row['updated'] > tasks[key]['updated']:
                tasks[key] = row
        for session in self.cache.values():
            row = session.result()
            if not row or now - row['updated'] > 86400:
                continue
            key = (row['source'], row.get('sessionId') or row['id'])
            old = tasks.get(key)
            if old:
                # Plugin estimates use last prompt/idle time. A real turn/end
                # wins over that estimate. Claude permissions exist only in hooks.
                if row['source'] == DSH:
                    row['id'] = old['id']
                    if row['updated'] < old['started'] - 2:
                        row = dict(old, transcript=row['transcript'])
                elif old['updated'] >= row['updated']:
                    # PreToolUse can follow AskUserQuestion. An actual new prompt wins.
                    new_turn = old['started'] > row['updated']
                    terminal = old['status'] == 'done' and row['status'] in ('interrupted', 'error')
                    asking = old['status'] == 'running' and row['status'] == 'waiting'
                    if new_turn or not (terminal or asking):
                        detail = old['detail'] or ('' if new_turn else row['detail'])
                        row = dict(old, transcript=row['transcript'], detail=detail)
                if row['title'] == row['source']:
                    row['title'] = old['title']
                if session.custom:
                    row['title'] = session.custom
            tasks[key] = row
        return list(tasks.values())
