"""Exercise actual profile loaders with a fake CLI and temporary homes."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

client = Path('pam-sync.py').resolve()
pin = hashlib.sha256(client.read_bytes()).hexdigest()
assert Path("docs/pam-sync.md").read_text().count(pin) == 2
sources = ['servers/lab-old-srv1-dev', 'servers/lab-app-srv1-dev']
rows = [dict(type='ssh', path=p) for p in [sources[1],sources[1][:-4]]]
rows += [dict(type='ssh',path=sources[0][:-4],requireMfa=True)]
rows += [dict(type='ssh',path='bad/$(false)'), dict(type='db',path='lab-db-srv1')]
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    os.environ.update(HOME=tmp, PATH=tmp+os.pathsep+os.environ['PATH'],
                      CLIENT=str(client), ROWS=json.dumps(rows))
    cli = root/'infisical'
    cli.write_text('''#!/bin/sh
if [ "$2" = accounts ]; then echo "$ROWS"
elif [ "$3" = servers/lab-old-srv1 ]; then
    [ "$*" = "pam access servers/lab-old-srv1 --duration 5m -- true" ] || exit 2
    echo check >> "$HOME/mfa"
    exit "${DENY:-0}"
elif [ "$3" = servers/lab-old-srv1-dev ]; then echo corrupt
elif [ "$4" = --duration ] && [ "$5" = 5m ]; then cat "$CLIENT"
else echo "$3 $5"; fi
''')
    cli.chmod(0o700)
    (root/'py').write_text('#!/bin/sh\nshift\nexec python3 "$@"\n')
    (root/'py').chmod(0o700)
    for shell, filename, source in [('zsh','.zshrc','source ~/.zshrc'),
                                    ('pwsh','profile.ps1', '$PROFILE = "$HOME/profile.ps1"; . $PROFILE')]:
        profile = root/filename
        original = '# keep\nfunction app-srv1 { infisical pam access servers/lab-app-srv1 --duration 4h }\n'
        if shell == 'zsh':
            keep = '# dotnetup: begin\nexport KEEP_ME=1\n# dotnetup: end\n'
            original = ('# keep\nfunction app-srv1() {\n'
                        '    infisical pam access servers/lab-app-srv1 --duration 4h\n}\n'
                        + keep + 'function app-srv1-dev {\n'
                        '    infisical pam access servers/lab-app-srv1-dev --duration 1h\n}\n'
                        'old-srv1 () { infisical pam access servers/lab-old-srv1 --duration 4h }\n')
        profile.write_text(original)
        cmd = [sys.executable, str(client), pin, str(profile), *sources]
        log = root/'mfa'
        log.unlink(missing_ok=True)
        if shell == 'zsh':
            for custom in (original.replace(' --duration 4h', ' --duration 4h; echo custom'),
                           original.replace('servers/lab-app-srv1 ', 'other/lab-app-srv1 ')):
                profile.write_text(custom)
                failed = subprocess.run(cmd, capture_output=True)
                assert failed.returncode and b'Existing custom command' in failed.stderr
                assert profile.read_text() == custom and not log.exists()
            profile.write_text(original)
        for policy in (False, None):
            insecure = [dict(row,requireMfa=policy) for row in rows]
            result = subprocess.run(cmd,env=dict(os.environ,ROWS=json.dumps(insecure)),capture_output=True)
            assert result.returncode and not log.exists() and profile.read_text()==original
        denied = dict(os.environ,DENY='1')
        assert subprocess.run(cmd,env=denied,capture_output=True).returncode
        assert profile.read_text()==original and not list(root.glob(filename+'.bak-*'))
        subprocess.run(cmd,check=True)
        installed = profile.read_text()
        if shell == 'zsh':
            assert keep in installed and ' --duration 1h' not in installed
            assert installed.count('function app-srv1 ') == 1
        assert installed.startswith('# keep') and '4h' not in installed and 'db-srv1' not in installed
        assert next(root.glob(filename+'.bak-*')).read_text()==original
        subprocess.run(cmd,check=True)
        assert profile.read_text()==installed
        if shutil.which(shell):
            run = [shell, '-f' if shell=='zsh' else '-NoProfile', '-c', source+
                   '; pam-sync; app-srv1; app-srv1-dev; app-srv1-dev 30m']
            output = subprocess.check_output(run,text=True)
            for item in ['Managed shortcuts:', 'app-srv1 8h','app-srv1-dev 12h','app-srv1-dev 30m']:
                assert item in output, output
            failed = subprocess.run(run,env=dict(os.environ,CLIENT=str(cli)),capture_output=True,text=True)
            assert 'No matching toolbox' in failed.stderr and profile.read_text()==installed
        else:
            print('Skipped shell execution:',shell)
        assert log.read_text().splitlines()==['check','check']
        changed = [*cmd]
        changed[2] = '0'*64
        assert subprocess.run(changed,env=denied,capture_output=True).returncode
        assert profile.read_text()==installed and len(log.read_text().splitlines())==3
        duplicate = dict(os.environ,ROWS=json.dumps(rows+rows))
        assert subprocess.run(cmd,env=duplicate,capture_output=True).returncode!=0
        assert profile.read_text()==installed
