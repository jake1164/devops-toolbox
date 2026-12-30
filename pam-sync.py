"""Workstation installer. Run from verified bytes with Python 3.9+."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

BEGIN = '# >>> pam-sync managed >>>'
END = '# <<< pam-sync managed <<<'
# This small loader is embedded in the shell profile. Never execute partial
# command output, shell banners, or code with a different digest.
LOADER = """import hashlib,subprocess,sys
pin,profile,*sources=sys.argv[1:]
for account in sources:
    try:
        data=subprocess.run(['infisical','pam','access',account,'--duration','5m','--','cat','/usr/local/share/devops-toolbox/pam-sync.py'],stdout=subprocess.PIPE,timeout=45,check=True).stdout
    except (subprocess.CalledProcessError,subprocess.TimeoutExpired):
        continue
    if hashlib.sha256(data).hexdigest()==pin:
        exec(compile(data,'pam-sync.py','exec'),{'__name__':'__main__'})
        break
    print('Unexpected installer digest from '+account,file=sys.stderr)
else:
    sys.exit('No matching toolbox installer. Profile unchanged.')
"""

def render(rows, sources, pin, ps):
    targets = {}
    for row in rows:
        if row['type'].lower() != 'ssh' or row.get('access') == 'unavailable':
            continue
        target = row['path'].strip('/')
        match = re.fullmatch(r'(?:[a-z0-9_-]+/)*[a-z0-9]+-([a-z][a-z0-9-]*-srv[0-9]+(?:-dev)?)', target)
        if not match:
            continue
        name = match[1]
        if name in targets:
            raise ValueError('Ambiguous shortcut: ' + name)
        targets[name] = target
    if not sources or not all(re.fullmatch(r'(?:[a-z0-9_-]+/)*[a-z0-9]+-[a-z][a-z0-9-]*-srv[0-9]+-dev', s) for s in sources) or not set(sources).intersection(targets.values()):
        raise ValueError('Check configured development accounts and current Infisical login')
    if not re.fullmatch('[0-9a-f]{64}', pin):
        raise ValueError('Invalid digest')
    args = ' '.join(sources)
    if ps:
        lines = [BEGIN, '''function global:pam-sync {
    $loader = @'
%s
'@
    py -3 -I -B -c $loader %s "$PROFILE" %s
    if ($LASTEXITCODE -eq 0) { Write-Host 'Open a new terminal for updated shortcuts.' }
}''' % (LOADER.rstrip(), pin, args)]
    else:
        lines = [BEGIN, '''function pam-sync {
    python3 -I -B - %s "$HOME/.zshrc" %s <<'PAM_PYTHON'
%s
PAM_PYTHON
    local result=$?
    if (( result == 0 )); then print 'Open a new terminal for updated shortcuts.'; fi
    return $result
}''' % (pin, args, LOADER.rstrip())]
    for name, target in sorted(targets.items()):
        var, default = ('PAM_DEV_DURATION','12h') if name.endswith('-dev') else ('PAM_ADMIN_DURATION','8h')
        if ps:
            lines.append("""function global:%s {
    param([string]$Duration)
    if (!$Duration) { $Duration = $env:%s }
    if (!$Duration) { $Duration = '%s' }
    infisical pam access '%s' --duration $Duration
}""" % (name,var,default,target))
        else:
            lines.append('function %s { command infisical pam access %s --duration "${1:-${%s:-%s}}" }' % (name,target,var,default))
    lines.insert(1, '# pam-sync digest ' + pin)
    return '\n'.join(lines + [END]), targets

def authorize_install(rows, source):
    # Require an explicit server policy. Never fall back to a non-MFA account.
    admin = source.removesuffix('-dev')
    matches = [row for row in rows if row['type'].lower() == 'ssh'
               and row['path'].strip('/') == admin]
    if len(matches) != 1 or matches[0].get('requireMfa') is not True:
        raise SystemExit('Installation requires an MFA-protected SSH account: ' + admin)
    print('Authorize shortcut installation through ' + admin, flush=True)
    subprocess.run(['infisical', 'pam', 'access', admin, '--duration', '5m',
                    '--', 'true'], check=True)


def update(profile, block, targets, pin, authorize):
    original = profile.read_bytes() if profile.exists() else b''
    text = original.decode('utf-8')
    newline = '\r\n' if '\r\n' in text else '\n'
    text = text.replace('\r\n','\n')
    trusted = False
    if BEGIN in text or END in text:
        if text.count(BEGIN)!=1 or text.count(END)!=1 or text.index(END)<text.index(BEGIN):
            raise ValueError('Damaged managed block')
        managed = text[text.index(BEGIN):text.index(END)]
        trusted = ('# pam-sync digest ' + pin) in managed.splitlines()
        text = text[:text.index(BEGIN)] + text[text.index(END)+len(END):].removeprefix('\n')
    for name, target in targets.items():
        # Only migrate the original single-command functions for this exact path.
        escaped = re.escape(name)
        header = rf'function[ \t]+{escaped}'
        if profile.suffix.lower() != '.ps1':
            parens = r'[ \t]*\([ \t]*\)'
            header = rf'(?:{header}(?:{parens})?|{escaped}{parens})'
        legacy = (rf'(?m)^[ \t]*{header}[ \t]*\{{\s*infisical pam access '
                  + re.escape(target) + r' --duration [0-9]+[hm]\s*\}[ \t]*$\n?')
        text = re.sub(legacy, '', text)
    for name in [*targets, 'pam-sync']:
        if re.search(r'(?im)^[ \t]*(?:function\s+(?:global:)?|alias\s+|set-alias\s+|new-alias\s+)'+re.escape(name)+r'(?=[\s=(]|$)|^[ \t]*'+re.escape(name)+r'\s*\(',text):
            raise ValueError('Existing custom command: '+name)
    output = (text.rstrip('\n')+'\n'+block+'\n').replace('\n',newline).encode()
    if output == original:
        return
    if not trusted:
        authorize()
    profile.parent.mkdir(parents=True,exist_ok=True)
    if original and BEGIN.encode() not in original:
        shutil.copy2(profile,str(profile)+'.bak-'+str(time.time_ns()))
    with tempfile.NamedTemporaryFile(dir=profile.parent,delete=False) as f:
        tmp = Path(f.name)
    try:
        tmp.write_bytes(output)
        if profile.exists():
            shutil.copymode(profile,tmp)
            if profile.read_bytes()!=original:
                raise RuntimeError('Profile changed during sync')
        os.replace(tmp,profile)
    finally:
        tmp.unlink(missing_ok=True)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('pin')
    parser.add_argument('profile', type=Path)
    parser.add_argument('sources', nargs='+')
    args = parser.parse_args()
    ps = args.profile.suffix.lower()=='.ps1'
    if not ps and args.profile.name!='.zshrc':
        parser.error('Expected PowerShell profile or .zshrc')
    rows = json.loads(subprocess.check_output(['infisical','pam','accounts','get','-o','json']))
    block, targets = render(rows,args.sources,args.pin,ps)
    update(args.profile.resolve(), block, targets, args.pin,
           lambda: authorize_install(rows, args.sources[0]))
    print('Managed shortcuts:', ', '.join(sorted(targets)))

if __name__ == '__main__':
    main()
