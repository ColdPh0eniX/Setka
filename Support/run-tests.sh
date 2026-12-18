#!/bin/zsh
# Tests run only in a temporary source copy under an external macOS sandbox.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
exec /usr/bin/python3 - "$ROOT" "$@" <<'PY'
import datetime, hashlib, json, os, pathlib, pwd, shutil, subprocess, sys, tempfile
source = pathlib.Path(sys.argv[1]).resolve()
workspace = pathlib.Path(tempfile.mkdtemp(prefix='setka-tests-', dir='/private/tmp'))
keep = os.environ.get('SETKA_TEST_KEEP_WORKSPACE') == '1'
try:
    home = pathlib.Path(pwd.getpwuid(os.getuid()).pw_dir).resolve()
    copy = workspace / 'source'
    copy.mkdir()
    for top in ['Sources', 'Tests', 'Support']:
        for path in (source / top).rglob('*'):
            if path.is_symlink():
                raise RuntimeError('Test inputs must not contain symbolic links: ' + str(path))
        shutil.copytree(source / top, copy / top)
    shutil.copy2(source / 'Package.swift', copy / 'Package.swift')
    test_sockets = workspace / 'ipc-tests'
    test_sockets.mkdir()
    # Always exercise the same denial rules, including on a Mac with no Setka profile.
    control = workspace / 'blocked-data' / 'settings.json'
    control.parent.mkdir()
    control.write_text('{}')
    blocked = [home / 'Library/Application Support/Setka',
               home / 'Library/Application Support/Setka2',
               pathlib.Path('/Applications/Setka.app'),
               pathlib.Path('/Applications/Setka2.app'), control.parent]
    quote = lambda value: json.dumps(str(value), ensure_ascii=False)
    profile = '(version 1)\n(allow default)\n(deny network*)\n'
    for path in blocked:
        profile += '(deny file-read* file-write* (subpath ' + quote(path.resolve()) + '))\n'
    profile += '(deny file-write* (subpath ' + quote(source) + '))\n'
    profile += '(allow network-bind (local unix-socket (subpath ' + quote(test_sockets) + ')))\n'
    profile += '(allow network-outbound (remote unix-socket (subpath ' + quote(test_sockets) + ')))\n'
    # Optional additional live projects can be excluded by a containing review.
    for item in os.environ.get('SETKA_TEST_EXTRA_DENY', '').split(os.pathsep):
        if item:
            profile += '(deny file-read* file-write* (subpath ' + quote(pathlib.Path(item).resolve()) + '))\n'
    profile_file = workspace / 'isolation.sb'
    profile_file.write_text(profile)
    prefix = ['/usr/bin/sandbox-exec', '-f', str(profile_file)]
    probes = []
    def probe(name, code, denied):
        result = subprocess.run(prefix + ['/usr/bin/python3', '-c', code], capture_output=True, text=True)
        probes.append({'name': name, 'exit_code': result.returncode, 'stderr': result.stderr})
        if denied:
            if result.returncode == 0 or 'PermissionError' not in result.stderr:
                raise RuntimeError('Isolation preflight did not deny ' + name)
        elif result.returncode:
            raise RuntimeError('Isolation preflight failed: ' + name + '\n' + result.stderr)
    probe('blocked-data-read', 'open(' + repr(str(control)) + ',"rb").close()', True)
    live_settings = blocked[0] / 'settings.json'
    if live_settings.is_file():
        probe('live-data-read', 'open(' + repr(str(live_settings)) + ',"rb").close()', True)
    probe('live-source-write-open', 'import os;os.open(' + repr(str(source / 'Package.swift')) + ',os.O_WRONLY)', True)
    probe('tcp-outbound', 'import socket;socket.socket().connect(("127.0.0.1",49231))', True)
    socket_path = str(test_sockets / 'preflight.sock')
    probe('isolated-unix-bind-connect', 'import socket,os; p=' + repr(socket_path) + ';s=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM);s.bind(p);s.listen(1);c=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM);c.connect(p);a,_=s.accept();a.close();c.close();s.close();os.unlink(p)', False)
    for directory in ['home', 'tmp', 'data']:
        (workspace / directory).mkdir()
    environment = dict(os.environ, HOME=str(workspace / 'home'), CFFIXED_USER_HOME=str(workspace / 'home'),
        TMPDIR=str(workspace / 'tmp'), XDG_DATA_HOME=str(workspace / 'data'),
        SETKA_IPC_TEST_DIRECTORY=str(test_sockets))
    # A caller may export only a destination within this same isolated workspace.
    if os.environ.get('SETKA_UI_SNAPSHOT_PATH'):
        environment['SETKA_UI_SNAPSHOT_PATH'] = str(workspace / 'workshop-shelf.png')
    command = prefix + ['/usr/bin/swift', 'test', '--package-path', str(copy),
        '--scratch-path', str(workspace / 'build'), '--disable-sandbox', '--jobs', '4'] + sys.argv[2:]
    inputs = {str(path.relative_to(copy)): hashlib.sha256(path.read_bytes()).hexdigest()
              for path in copy.rglob('*') if path.is_file()}
    receipt = {'started': datetime.datetime.now().astimezone().isoformat(), 'source': str(copy),
        'profile_sha256': hashlib.sha256(profile.encode()).hexdigest(), 'probes': probes,
        'command': command, 'inputs': inputs,
        'notes': 'Foundation may ignore HOME/TMPDIR. Explicit denials protect live data and source. Only the inner SwiftPM sandbox is disabled.'}
    (workspace / 'receipt.json').write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + '\n')
    print('Isolation checks passed. Test workspace: ' + str(workspace), flush=True)
    result = subprocess.run(command, env=environment)
    receipt.update(finished=datetime.datetime.now().astimezone().isoformat(), exit_code=result.returncode)
    (workspace / 'receipt.json').write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + '\n')
    if keep:
        print('Preserved test evidence: ' + str(workspace), flush=True)
    sys.exit(result.returncode)
except Exception as error:
    keep = True
    print('Tests stopped before unsafe continuation: ' + str(error), file=sys.stderr)
    print('Evidence workspace: ' + str(workspace), file=sys.stderr)
    sys.exit(1)
finally:
    if not keep:
        # Never descend into volumes mounted inside the test HOME.
        if workspace.is_symlink() or os.path.ismount(workspace):
            raise RuntimeError('Test workspace changed; cleanup stopped: ' + str(workspace))
        subprocess.run(['/bin/rm', '-rfx', str(workspace)], check=True)
        if os.path.lexists(workspace):
            raise RuntimeError('Test workspace remains: ' + str(workspace))
PY
