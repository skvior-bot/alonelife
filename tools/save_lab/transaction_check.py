"""Exercise the game's save transaction with Godot 4 and Python 3.9+.

From the game root in PowerShell, using the editor executable:
    py -3 tools/save_lab/transaction_check.py 'C:\\Godot\\Godot.exe'
Every run retains its printed scratch directory, including run.jsonl and job logs.
"""
import argparse
import contextlib
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import traceback
import uuid
import zipfile

HERE = Path(__file__).resolve().parent
MAIN = 'save_data_1.json'
BAK = MAIN + '.bak'
LOCK = MAIN + '.lock'
TIMEOUT = 45


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def fields(seed):
    return dict(day=seed, time_hour=seed % 24, time_minu=seed % 60, money=seed * 7,
                stamina=seed % 100, inspiration=(seed + 1) % 100, week=seed % 7 + 1,
                time_period='深夜', player_name=f'Txn 雪 {seed}')


def migrated(legacy):
    return dict(legacy, game_phase='unknown', story_step='unknown',
                resume_point='unknown', hundred_day_start=0)


def v2_fields(seed):
    return dict(fields(seed), game_phase='main', story_step=f'test_step_{seed}',
                resume_point='test_room', hundred_day_start=4)


def raw(seed):
    # A valid legacy flat object with deliberately distinct whitespace/key order/encoding.
    return (' \r\n' + json.dumps(fields(seed), ensure_ascii=True, indent=3) + '\r\n').encode()


def contents(data, seed):
    actual = json.loads(data)
    wanted = dict(v2_fields(seed), save_version=2)
    require(actual == wanted and all(type(actual[k]) is type(v) for k, v in wanted.items()),
            f'expected all V2 fields and version of generation {seed}, got {actual!r}')


def snapshot(directory):
    result = {}
    for p in sorted(directory.rglob('*')):
        require(not p.is_symlink(), f'unexpected symlink {p}')
        result[p.relative_to(directory).as_posix()] = ('dir' if p.is_dir() else
            {'sha256': sha(p.read_bytes()), 'mtime_ns': p.stat().st_mtime_ns})
    return result


# Bracket precisely the real rename. The probe only signals/waits; the original call
# still determines the return code, including in the failure tests.
PROBE = '''
func _txn_lab_probe(side: String, src: String, dst: String, code: int) -> void:
\tvar job := OS.get_environment("TXN_JOB")
\tvar target := ProjectSettings.globalize_path(dst).simplify_path()
\tif target != OS.get_environment("TXN_TARGET"):
\t\treturn
\tvar note := {"source": ProjectSettings.globalize_path(src).simplify_path(), "target": target,
\t\t"side": side, "error": code, "pid": OS.get_process_id()}
\tvar pending := job.path_join(side + ".pending")
\tvar f := FileAccess.open(pending, FileAccess.WRITE)
\tif f == null:
\t\tOS.crash("transaction probe could not open its marker")
\tf.store_string(JSON.stringify(note))
\tf.close()
\tif DirAccess.rename_absolute(pending, job.path_join(side + ".json")) != OK:
\t\tOS.crash("transaction probe could not publish its marker")
\tif side == OS.get_environment("TXN_SIDE"):
\t\tvar deadline := Time.get_ticks_msec() + 120000
\t\twhile not FileAccess.file_exists(job.path_join("release")):
\t\t\tif Time.get_ticks_msec() > deadline:
\t\t\t\tOS.crash("transaction probe lost its coordinator")
\t\t\tOS.delay_msec(10)
'''


def instrument(text):
    # Restrict matching to the specified function; never patch some other rename.
    header = re.compile(r'^func _replace_verified\(source: String, target: String, bytes: PackedByteArray\)[^\n]*:\s*$', re.M)
    matches = list(header.finditer(text))
    require(len(matches) == 1, 'expected one production _replace_verified signature')
    start = matches[0].end()
    end = re.search(r'^\S', text[start:], re.M)
    stop = len(text) if end is None else start + end.start()
    anchor = re.compile(r'^(?P<i>[ \t]+)var error := DirAccess\.rename_absolute\(source, target\)[ \t]*$', re.M)
    body = text[start:stop]
    lines = list(anchor.finditer(body))
    require(len(lines) == 1, 'expected one real rename anchor in _replace_verified')
    line = lines[0]
    indent = line['i']
    injected = (indent + '_txn_lab_probe("before", source, target, -1)\n' + line[0] + '\n' +
                indent + '_txn_lab_probe("after", source, target, error)')
    helper = PROBE if '\t' in indent else PROBE.replace('\t', indent)
    script = text[:start] + body[:line.start()] + injected + body[line.end():] + text[stop:] + '\n' + helper
    # In the private copy split the real buffer write and pause after the first half.
    line = '\tvar written := file.store_buffer(bytes)'
    require(script.count(line) == 1, 'write anchor')
    return script.replace(line, '\tvar written := file.store_buffer(bytes.slice(0, bytes.size() >> 1))\n\tfile.flush()\n\t_txn_lab_probe("partial", path, path.get_slice(".json", 0) + ".json", -1)\n\twritten = written and file.store_buffer(bytes.slice(bytes.size() >> 1))')


class Lab:
    def __init__(self, engine, root):
        self.engine = engine
        self.root = root
        self.name = 'AloneLife-Txn-' + uuid.uuid4().hex
        self.jobs = root / 'jobs'
        self.jobs.mkdir()
        self.seq = 0
        self.controls = {}

    def log(self, event, **data):
        with (self.root / 'run.jsonl').open('a', encoding='utf-8') as f:
            print(json.dumps(dict(event=event, **data), ensure_ascii=True), file=f)

    def project(self, name):
        project = self.root / name
        scripts = project / 'scripts'
        scripts.mkdir(parents=True)
        for filename in ('save_manager.gd', 'save_data.gd'):
            original = (HERE.parents[1] / 'scripts' if name == 'plain' else self.root / 'plain/scripts') / filename
            data = original.read_bytes()
            if name == 'instrumented' and filename == 'save_manager.gd':
                data = instrument(data.decode('utf-8-sig').replace('\r\n', '\n')).encode('utf-8')
            (scripts / filename).write_bytes(data)
            self.log('script', project=name, file=filename, sha256=sha(data))
        shutil.copyfile(HERE / 'transaction_check.gd', project / 'transaction_check.gd')
        (project / 'project.godot').write_text(f'''config_version=5
[application]
config/name="{self.name}"
config/use_custom_user_dir=true
config/custom_user_dir_name="{self.name}"
[debug]
file_logging/enable_file_logging=false
[rendering]
renderer/rendering_method="gl_compatibility"
''', encoding='utf-8')
        case = Case(self, 'import-' + name)
        case.finish(case.start('import', project=name), result=False)


class Case:
    def __init__(self, lab, name):
        self.lab = lab
        self.name = name
        base = lab.root / name
        base.mkdir()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith('TXN_')}
        for key in ('HOME', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA', 'XDG_DATA_HOME', 'XDG_CONFIG_HOME',
                    'XDG_CACHE_HOME', 'XDG_STATE_HOME', 'XDG_RUNTIME_DIR', 'TMP', 'TEMP', 'TMPDIR'):
            path = base / key.lower()
            path.mkdir(mode=0o700)
            self.env[key] = str(path)
        if os.name == 'nt':
            data = Path(self.env['APPDATA'])
        elif sys.platform == 'darwin':
            data = Path(self.env['HOME']) / 'Library/Application Support'
        else:
            data = Path(self.env['XDG_DATA_HOME'])
        self.user = data / lab.name
        self.user.mkdir(parents=True)
        self.main, self.bak, self.lock = (self.user / n for n in (MAIN, BAK, LOCK))
        # Independent sentinel in the usual (synthetic) production location.
        control = data / ('Godot' if os.name == 'nt' or sys.platform == 'darwin' else 'godot') / 'app_userdata/Alonelife'
        control.mkdir(parents=True)
        for n in (MAIN, BAK, 'auto_save_data_1.json', 'settings.cfg'):
            (control / n).write_bytes(('control ' + n).encode())
        lab.controls[control] = snapshot(control)

    def start(self, op, seed=91, slot=1, project='plain', side='', target='', deny=False):
        self.lab.seq += 1
        job = self.lab.jobs / f'{self.lab.seq:03}-{self.name}-{op}'
        job.mkdir()
        proj = self.lab.root / project
        env = dict(self.env, TXN_ROOT=self.lab.root.as_posix(), TXN_USER='' if deny else self.user.as_posix(),
                   TXN_PROJECT=proj.as_posix(), TXN_JOB=job.as_posix(), TXN_SIDE=side,
                   TXN_TARGET=(self.user / target).as_posix() if target else '')
        cmd = [str(self.lab.engine), '--headless', '--path', str(proj), '--log-file', str(job / 'godot.log')]
        if op == 'import':
            cmd += ['--import']
        else:
            cmd += ['--quit-after', '5', '--script', 'res://transaction_check.gd', '--', op, str(seed), str(slot)]
        with (job / 'process.log').open('wb') as f:
            p = subprocess.Popen(cmd, env=env, cwd=self.lab.root, stdin=subprocess.DEVNULL, stdout=f, stderr=subprocess.STDOUT)
        self.lab.log('launch', job=job.name, pid=p.pid, project=project, seed=seed, slot=slot, target=target, side=side)
        return p, job

    def finish(self, running, rc=0, result=True):
        p, job = running
        try:
            code = p.wait(timeout=TIMEOUT)
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
        self.lab.log('exit', job=job.name, code=code)
        require(code == rc, f'{job}: expected exit {rc}, got {code}')
        for log in ('godot.log', 'process.log'):
            path = job / log
            if path.exists():
                require('SCRIPT ERROR:' not in path.read_text(encoding='utf-8', errors='replace'), f'script error in {path}')
        if result:
            reply = json.loads((job / 'result.json').read_bytes())
            require(reply['user'] == self.user.as_posix() and type(reply['ok']) is bool, f'{job}: bad reply {reply}')
            return reply

    def call(self, op, ok, **kw):
        reply = self.finish(self.start(op, **kw))
        require(reply['ok'] is ok, f'{self.name} {op}: expected {ok}, got {reply}')
        return reply

    def disk(self, label):
        state = snapshot(self.user)
        self.lab.log('disk', case=self.name, label=label, files=state)
        return state

    def read(self, source, seed=0, op='load', slot=1, v2=False, expected=None):
        before = self.disk('before ' + op)
        reply = self.call(op, bool(source), slot=slot)
        require(reply['source'] == source, f'{self.name}: expected source {source!r}, got {reply}')
        wanted = expected if expected is not None else (v2_fields(seed) if v2 else migrated(fields(seed)))
        require(reply['memory'] == (wanted if source else reply['before']), f'{self.name}: wrong memory {reply}')
        require(before == self.disk('after ' + op), f'{self.name}: read changed disk')

    @contextlib.contextmanager
    def held(self, target, side):
        p, job = self.start('save', seed=44, project='instrumented', target=target, side=side)
        marker = job / (side + '.json')
        try:
            deadline = time.monotonic() + TIMEOUT
            while not marker.exists():
                require(p.poll() is None and time.monotonic() < deadline, f'{job}: did not reach {side} {target}')
                time.sleep(0.02)
            note = json.loads(marker.read_bytes())
            src = Path(note['source']).resolve(strict=False)
            require(src.parent == self.user and src not in (self.main, self.bak) and
                    Path(note['target']) == self.user / target and note['pid'] == p.pid and note['side'] == side,
                    f'unexpected rename marker {note}')
            require(side != 'after' or note['error'] == 0, f'rename already failed: {note}')
            require(self.lock.is_dir(), 'writer did not hold the slot directory lock')
            self.disk(f'{side} rename to {target}')
            if side == 'before':
                if target == BAK:
                    require(src.read_bytes() == raw(22), 'staged backup is not exact previous main')
                else:
                    contents(src.read_bytes(), 44)
            yield p, job, src
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()

    def old_pair(self):
        self.main.write_bytes(raw(22))
        self.bak.write_bytes(raw(11))
        self.disk('seed')


def rotations(c):
    c.call('has', False)
    c.call('save', True, seed=11)
    first = c.main.read_bytes()
    contents(first, 11)
    require(not c.bak.exists(), 'unexpected first-save backup')
    c.read('main', 11, v2=True)
    c.call('has', True)
    c.call('save', True, seed=22)
    contents(c.main.read_bytes(), 22)
    require(c.bak.read_bytes() == first, 'first backup differs byte-for-byte')
    c.main.write_bytes(raw(22))
    c.call('save', True, seed=33)
    contents(c.main.read_bytes(), 33)
    require(c.bak.read_bytes() == raw(22), 'rotation reserialized or lost previous main')
    require(not c.lock.exists(), 'successful writer left the lock')
    c.read('main', 33, v2=True)
    before = c.disk('before identical retry')
    c.call('save', True, seed=33)
    require(before == c.disk('after identical retry'), 'identical retry rotated the previous generation')


def guarded(c):
    before = c.disk('before denied save')
    c.finish(c.start('save', deny=True), rc=78, result=False)
    require(before == c.disk('after denied save'), 'guard allowed a write')


def missing(c):
    (c.user / 'save_data_2.json').write_bytes(raw(77))
    c.read('', op='load_after_success')
    c.call('has', False)
    for slot in (0, 6):
        before = c.disk('invalid slot')
        for op in ('save', 'load', 'has', 'delete'):
            c.call(op, False, slot=slot)
        require(before == c.disk('invalid slot after'), 'invalid slot modified files')


def fallback(c, damage):
    if damage is not None:
        c.main.write_bytes(damage)
    c.bak.write_bytes(raw(22))
    before = c.disk('before has/load')
    c.call('has', True)
    c.read('backup', 22)
    require(before == c.disk('after has/load'), 'has/load modified fixtures')


def rejected(c, data, backup=None):
    c.main.write_bytes(data)
    if backup is not None:
        c.bak.write_bytes(backup)
    c.read('')


def unknown(c, target):
    c.old_pair()
    target_path = c.user / target
    target_path.write_bytes(json.dumps(dict(fields(22), save_version=999)).encode())
    if target == MAIN:
        c.read('')  # A newer format must not be hidden by falling back to .bak.
    main, backup = c.main.read_bytes(), c.bak.read_bytes()
    c.call('save', False)
    c.call('delete', False)
    require(c.main.read_bytes() == main and c.bak.read_bytes() == backup, 'overwrote unknown-version evidence')


def directory(c, target):
    path = c.user / target
    path.mkdir()
    marker = path / 'keep'
    marker.write_bytes(b'CONTROL')
    if target == MAIN:
        c.bak.write_bytes(raw(11))
        c.read('')
    else:
        c.main.write_bytes(raw(22))
    c.call('save', False)
    require(path.is_dir() and marker.read_bytes() == b'CONTROL', 'replaced a directory')
    if target == MAIN:
        require(c.bak.read_bytes() == raw(11), 'directory rotated over valid backup')
    else:
        require(c.main.read_bytes() == raw(22), 'main changed with unusable backup path')


def delete(c, backup_only):
    c.bak.write_bytes(raw(11))
    if not backup_only:
        c.main.write_bytes(raw(22))
    c.call('delete', True)
    require(not c.main.exists() and not c.bak.exists(), 'delete left an active save')
    archived = [p for p in c.user.rglob('*') if p.is_file() and p.read_bytes() == raw(11)]
    require(not archived, 'delete left an extra copy of the backup')
    c.disk('deleted')
    c.call('has', False)
    c.read('')


def contention(c):
    c.old_pair()
    with c.held(MAIN, 'before') as (p, job, src):
        before = c.disk('before contenders')
        c.call('save', False, seed=55)
        c.call('delete', False)
        c.read('main', 22)
        require(before == c.disk('after contenders'), 'another process disturbed the lock holder')
        (job / 'release').touch()
        reply = c.finish((p, job))
        require(reply['ok'] is True, 'original writer did not commit')
    require(not c.lock.exists() and c.bak.read_bytes() == raw(22), 'incorrect lock release or rotation')
    c.read('main', 44, v2=True)
    c.call('save', True, seed=55)
    c.read('main', 55, v2=True)
    contents(c.bak.read_bytes(), 44)


def killed(c, target, side, first=False):
    if not first:
        c.old_pair()
    with c.held(target, side) as (p, job, src):
        staged = src.read_bytes() if side == 'before' else (c.user / target).read_bytes()
        p.kill()  # SIGKILL on POSIX; TerminateProcess on Windows. No cooperative exit.
        code = p.wait(timeout=TIMEOUT)
        require(code != 0 and not (job / 'result.json').exists(), 'writer exited normally')
        c.lab.log('external-kill', job=job.name, code=code, sha256=sha(staged))
    committed = target == MAIN and side == 'after'
    if first:
        require(not c.bak.exists(), 'invented a first-generation backup')
        if not committed:
            require(not c.main.exists(), 'uncommitted first save appeared')
            c.call('has', False)
            c.read('')
            return
    else:
        old_backup = raw(11) if target == BAK and side == 'before' else raw(22)
        require(c.bak.read_bytes() == old_backup, 'wrong backup at crash boundary')
    if committed:
        require(c.main.read_bytes() == staged, 'committed bytes changed after kill')
        contents(staged, 44)
    else:
        require(c.main.read_bytes() == raw(22), 'older main changed before commit')
    c.call('has', True)
    c.read('main', 44 if committed else 22, v2=committed)


@contextlib.contextmanager
def exclusive(path):
    # No FILE_SHARE_READ/WRITE/DELETE, unlike msvcrt.locking (a byte-range lock).
    import ctypes
    from ctypes import wintypes
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    open_file = kernel.CreateFileW
    open_file.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                          wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
    open_file.restype = wintypes.HANDLE
    close = kernel.CloseHandle
    close.argtypes = [wintypes.HANDLE]
    close.restype = wintypes.BOOL
    handle = open_file(str(path), 0x80000000, 0, None, 3, 0x80, None)
    if handle == ctypes.c_void_p(-1).value:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        yield
    finally:
        if not close(handle):
            raise ctypes.WinError(ctypes.get_last_error())


def rename_failure(c, fault, target=MAIN):
    c.old_pair()
    with c.held(target, 'before') as (p, job, src):
        if fault == 'missing-source':
            src.unlink()  # Only the staged file, after the manager has validated it.
            handle = contextlib.nullcontext()
        else:
            handle = exclusive(src if fault == 'locked-source' else c.user / target)
        with handle:
            (job / 'release').touch()
            reply = c.finish((p, job))
        note = json.loads((job / 'after.json').read_bytes())
        require(note['error'] != 0 and reply['ok'] is False, f'expected real rename failure, got {note}, {reply}')
    if target == BAK:
        require(c.main.read_bytes() == raw(22), 'backup failure damaged old main')
        if c.bak.exists():
            require(c.bak.read_bytes() == raw(11), 'backup failure left unexpected bytes')
        c.read('main', 22)
    else:
        require(c.bak.read_bytes() == raw(22), 'commit failure lost verified backup')
        if fault == 'locked-target':
            require(c.main.is_file(), 'lost the exclusively held target')
        if c.main.exists():
            require(c.main.read_bytes() == raw(22), 'unsuccessful commit left unexpected main')
        c.call('has', True)
        c.read('main' if c.main.exists() else 'backup', 22)
    require(not c.lock.exists(), 'failed writer left the lock')


def kill_partial(c):
    c.old_pair()
    with c.held(MAIN, 'partial') as (proc, job, src):
        damaged = src.read_bytes()
        require(0 < len(damaged) and not damaged.rstrip().endswith(b'}'), 'expected partial candidate')
        proc.kill()
        require(proc.wait(timeout=TIMEOUT) != 0, 'child exited normally')
    require(c.main.read_bytes() == raw(22) and c.bak.read_bytes() == raw(11), 'active file changed')
    c.read('main', 22)
    c.call('save', False)
    c.call('save', True, slot=2)


def precision(c):
    d = fields(22)
    d.update(money=9223372036854775807, day=-9223372036854775808, player_name='A" : { \\ 雪')
    data = json.dumps(d, ensure_ascii=True).encode()
    c.main.write_bytes(data)
    reply = c.call('load', True)
    require(reply['memory'] == migrated(d), 'int64 or escaped string changed')
    c.call('save', True)
    require(c.bak.read_bytes() == data, 'legacy bytes changed')


def ambiguous(c, pattern):
    d = json.dumps(fields(22))
    replacement = {'duplicate': '"day": 1, "day": 22', 'out-of-int64': '"day": 9223372036854775808', 'missing': '"other_field": 22', 'array': '"day": [22]', 'object': '"day": {}'}[pattern]
    c.main.write_bytes(d.replace('"day": 22', replacement).encode()); c.bak.write_bytes(raw(11))
    disk = c.disk('uncertain input')
    c.read(''); c.call('save', False); c.call('delete', False)
    require(c.disk('preserved') == disk, 'changed an uncertain image')


def protected(c):
    c.main.write_bytes(b'{'); c.bak.write_bytes(raw(22)); before = c.disk('damaged primary')
    c.read('backup', 22); c.call('save', False)
    require(c.disk('protected') == before, 'damaged evidence or only backup changed')


def auto(c):
    c.old_pair(); a = c.user / 'auto_save_data_1.json.bak'; a.write_bytes(raw(31))
    c.call('has_auto', True); reply = c.call('load_auto', True)
    require(reply['source'] == 'backup' and reply['memory'] == migrated(fields(31)), 'auto backup read')
    c.call('delete_auto', True); c.call('has_auto', False)
    require(c.main.read_bytes() == raw(22) and c.bak.read_bytes() == raw(11), 'auto crossed into manual')


def unreadable(c):
    c.old_pair(); c.main.chmod(0)
    try:
        require(not os.access(c.main, os.R_OK), 'requires unprivileged test user')
        c.call('load', False); c.call('save', False); c.call('delete', False)
    finally:
        c.main.chmod(0o600)
    require(c.main.read_bytes() == raw(22) and c.bak.read_bytes() == raw(11), 'changed inaccessible file')


def verify_commit_retry(c):
    c.old_pair()
    with c.held(MAIN, 'after') as (proc, job, _):
        if os.name == 'nt':
            lock = exclusive(c.main)
        else:
            lock = contextlib.nullcontext()
            c.main.chmod(0)
        try:
            with lock:
                (job / 'release').touch()
                require(not c.finish((proc, job))['ok'], 'unverified commit reported success')
        finally:
            if os.name != 'nt':
                c.main.chmod(0o600)
    contents(c.main.read_bytes(), 44)
    require(c.bak.read_bytes() == raw(22), 'unverified commit lost the previous progress')
    c.call('save', True, seed=44)
    require(c.bak.read_bytes() == raw(22), 'retry lost the previous progress')


def migrate_v1(c, versioned):
    data = dict(fields(22), save_version=1) if versioned else fields(22)
    original = json.dumps(data, ensure_ascii=True, indent=2).encode()
    c.main.write_bytes(original)
    expected = migrated(fields(22))
    c.read('main', 22, expected=expected)
    reply = c.call('migrate', True)
    require(reply['memory'] == expected, 'migration modified legacy resources')
    require(json.loads(c.main.read_bytes()) == dict(expected, save_version=2), 'migration did not persist V2')
    require(c.bak.read_bytes() == original, 'migration lost original legacy bytes')
    c.read('main', 22, expected=expected)
    before = c.disk('before repeated migration')
    c.call('migrate', True)
    require(c.disk('after repeated migration') == before, 'same-data migration rotated backup')


def v2_schema(c, kind):
    data = dict(v2_fields(22), save_version=2)
    if kind == 'missing':
        del data['story_step']
    elif kind == 'extra':
        data['unrecognized'] = 1
    elif kind == 'unversioned':
        del data['save_version']
    elif kind == 'wrong_version':
        data['save_version'] = 1
    elif kind == 'wrong_type':
        data['resume_point'] = 5
    elif kind == 'future':
        data['save_version'] = 3
    else:
        raise ValueError(kind)
    c.main.write_bytes(json.dumps(data).encode())
    c.bak.write_bytes(raw(11))
    before = c.disk('invalid V2')
    if kind == 'wrong_type':
        c.read('backup', 11)
    else:
        c.read('')
        c.call('delete', False)
    c.call('save', False)
    require(c.disk('preserved invalid V2') == before, 'invalid V2 evidence changed')


def cases():
    yield 'migrate-unversioned', migrate_v1, (False,)
    yield 'migrate-v1', migrate_v1, (True,)
    for kind in ('missing', 'extra', 'unversioned', 'wrong_version', 'wrong_type', 'future'):
        yield 'v2-' + kind, v2_schema, (kind,)

    yield 'partial-external-kill', kill_partial, ()
    yield 'int64-and-escaped-name', precision, ()
    for flag in ('duplicate', 'out-of-int64', 'missing', 'array', 'object'):
        yield 'uncertain-' + flag, ambiguous, (flag,)
    yield 'protect-sole-good-backup', protected, ()
    yield 'auto-manual-isolation', auto, ()
    if os.name == 'posix' and os.geteuid() != 0:
        yield 'unreadable', unreadable, ()
    if os.name == 'nt' or (os.name == 'posix' and os.geteuid() != 0):
        yield 'postcommit-verification-and-retry', verify_commit_retry, ()
    yield 'guard', guarded, ()
    yield 'rotations', rotations, ()
    yield 'missing', missing, ()
    yield 'backup-only', fallback, (None,)
    yield 'corrupt-main', fallback, (b'{',)
    yield 'both-invalid', rejected, (b'{', b'[]')
    yield 'missing-fields', rejected, (b'{"day":22}',)
    yield 'wrong-type', rejected, (json.dumps(dict(fields(11), week='bad')).encode(),)
    for target in (MAIN, BAK):
        label = 'main' if target == MAIN else 'backup'
        yield 'future-' + label, unknown, (target,)
        yield 'directory-' + label, directory, (target,)
    yield 'delete-pair', delete, (False,)
    yield 'delete-backup-only', delete, (True,)
    yield 'contention', contention, ()
    for target in (BAK, MAIN):
        label = 'main' if target == MAIN else 'backup'
        for side in ('before', 'after'):
            yield f'kill-{side}-{label}', killed, (target, side)
        yield 'real-failure-' + label, rename_failure, ('missing-source', target)
    for side in ('before', 'after'):
        yield 'first-kill-' + side, killed, (MAIN, side, True)
    if os.name == 'nt':
        for fault in ('locked-source', 'locked-target'):
            yield 'windows-' + fault, rename_failure, (fault,)


def main():
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument('godot', type=Path, help='path to the Godot 4 editor executable')
    args = cli.parse_args()
    engine = args.godot.resolve(strict=True)
    if os.name == 'nt' and engine.name.lower().endswith('_console.exe'):
        # The console wrapper launches a different PID. Kill the writer itself.
        engine = engine.with_name(engine.name[:-len('_console.exe')] + '.exe').resolve(strict=True)
    if sys.platform == 'darwin' and engine.is_dir() and engine.suffix == '.app':
        engine = (engine / 'Contents/MacOS/Godot').resolve(strict=True)
    root = Path(tempfile.mkdtemp(prefix='alone-txn-')).resolve()
    print(f'Logs and fixtures: {root}', flush=True)
    lab = Lab(engine, root)
    lab.log('run', engine=str(engine), platform=sys.platform, scratch=str(root))
    failed = 0
    try:
        lab.project('plain')
        lab.project('instrumented')
        for name, test, parameters in cases():
            c = Case(lab, name)
            try:
                test(c, *parameters)
                c.disk('final')
                print('PASS', name, flush=True)
                lab.log('pass', case=name)
            except Exception as exc:
                failed += 1
                print('FAIL', name, exc, flush=True)
                lab.log('fail', case=name, traceback=traceback.format_exc())
                c.disk('failure')
        if os.name != 'nt':
            print('SKIP native Windows exclusive handles (requires Windows)', flush=True)
            lab.log('skip', case='native-Windows-exclusive-handles', platform=sys.platform)
    except Exception as exc:
        failed += 1
        print('FAIL setup:', exc, flush=True)
        lab.log('fail', case='setup', traceback=traceback.format_exc())
    for path, before in lab.controls.items():
        if snapshot(path) != before:
            failed += 1
            print('FAIL control directory changed:', path)
            lab.log('fail', case='control', path=str(path))
    lab.log('summary', failures=failed)
    bundle = root / 'SaveManager-transaction-logs.zip'
    with zipfile.ZipFile(bundle, 'x', zipfile.ZIP_DEFLATED) as z:
        z.write(root / 'run.jsonl', 'run.jsonl')
        for f in sorted(lab.jobs.rglob('*.log')):
            z.write(f, f.relative_to(root))
    print(f'{failed} failure(s). Logs: {bundle}', flush=True)
    return int(bool(failed))


if __name__ == '__main__':
    sys.exit(main())
