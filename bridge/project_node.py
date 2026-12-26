"""Fixed, opt-in CMR47 test profile. No installation or network fallback."""
import hashlib
import os
import re
import shutil
import subprocess
import tarfile
import tempfile
from pathlib import Path
from contextvars import ContextVar
from .project_registry import CONFIG

APP = CONFIG.parent
BRANCH = "refonte-permissions-v2"
REQUIRED = {"security", "http", "site-gate", "site-operations"}
ENABLED = ContextVar("cmr_node", default=False)
PATTERN = r"backend/activation/permissions-v2-[a-z0-9-]+(?:[.]test)?[.]mjs"
PROFILE = {"profile": "cmr47-node-v2", "branch": BRANCH}


def approved(project):
    return (project.id == "cmr47" and project.branch == BRANCH and
            project.remote.lower() == "https://github.com/nanos47300/cmr47.git")


def check(ok, reason):
    if not ok:
        raise PermissionError(reason)


def hidden(args, **kw):
    return subprocess.run(args, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), **kw)


def linux():
    return [str(Path(os.environ['SystemRoot'])/'System32'/'wsl.exe'),'-d','Ubuntu','--exec']

NODE_FILE='node-v24.24.0-linux-x64.tar.xz'
NODE_SHA='e18f625c59096773a08eabc889e41a9b44a265478ca3ad36441b66f8216dde17'
CACHE=APP/'Outils'/'CMR47'
SUB='backend/activation/'
MANDATORY={SUB+'permissions-v2-'+k+'.test.mjs' for k in REQUIRED}
def wsl_path(p):
    r=hidden(linux()+['/usr/bin/wslpath','-a',str(p.resolve(strict=True))],
                     capture_output=True,timeout=25)
    s=r.stdout.decode('utf-8').strip()
    check(r.returncode==0 and re.fullmatch('/mnt/[a-z]/[^\r\n]+',s),'Chemin du dossier non reconnu dans Ubuntu.')
    return s

def archive():
    path=CACHE/NODE_FILE
    check(not path.is_symlink() and path.is_file() and path.stat().st_size<=48_000_000,'Archive locale invalide.')
    data=path.read_bytes()
    check(hashlib.sha256(data).hexdigest()==NODE_SHA,'Archive Node differente du fichier officiel. Aucun lancement.')
    return data

def extract(data,folder):
    import io
    # Only the node binary. Never unpack arbitrary paths, links, npm or install scripts.
    dst=folder/'node'
    with tarfile.open(fileobj=io.BytesIO(data),mode='r:xz') as tar:
        member=tar.getmember('node-v24.24.0-linux-x64/bin/node')
        check(member.isfile() and 0<member.size<250_000_000,'Binaire Node invalide.')
        with tar.extractfile(member) as inp,dst.open('xb') as f: shutil.copyfileobj(inp,f)
        check(dst.stat().st_size==member.size,'Extraction incomplete.')
    dst.chmod(0o755)
    return dst

def isolated(prefix,node,args,tree=None):
    cmd=linux()+['/usr/bin/timeout','--kill-after=5s','300s']+list(prefix)
    exe=node
    if isinstance(node,Path):
        exe='/opt/cmr47/node'
        cmd+=['--dir','/opt','--dir','/opt/cmr47','--ro-bind',wsl_path(node),exe]
    if tree is not None:
        cmd+=['--ro-bind',wsl_path(tree),'/work','--chdir','/work']
    cmd+=['--',exe,*args]
    with tempfile.TemporaryFile() as output:
        p=hidden(cmd,stdin=subprocess.DEVNULL,stdout=output,stderr=subprocess.STDOUT,
                         timeout=325 if tree else 30)
        output.seek(max(0,output.tell()-20000))
        return p.returncode,output.read().decode('utf-8','replace')

def node_runtime(prefix,folder):
    r=hidden(linux()+['/usr/bin/uname','-m'],capture_output=True,timeout=45)
    check(r.returncode==0 and r.stdout.strip()==b'x86_64','Ubuntu WSL x64 indisponible.')
    for node in ['/usr/bin/node','/usr/local/bin/node']:
        status,out=isolated(prefix,node,['--version'])
        if status==0 and re.fullmatch(r'v(?:22|24)[.]\d+[.]\d+',out.strip()):
            print('Node sous Bubblewrap :',out.strip())
            return node
        if status and ('bwrap:' in out and 'execvp' not in out):
            raise PermissionError('Bubblewrap indisponible : '+out.strip()[-260:])
    node=extract(archive(),folder)
    status,out=isolated(prefix,node,['--version'])
    check(status==0 and out.strip()=='v24.24.0','Echec Node portable sous Bubblewrap : '+out.strip()[-350:])
    print('Node portable verifie sous Bubblewrap :',out.strip())
    return node

def stage(root,tmp):
    # No .git, configuration, tokens, inherited node_modules or production data.
    files=['lib/permissions_v2/catalogue.dart',SUB+'permissions-v2-catalogue.json']
    for p in (root/SUB).glob('permissions-v2-*.mjs'):
        if re.fullmatch(r'permissions-v2-[a-z0-9-]+(?:[.]test)?[.]mjs',p.name):
            files.append(SUB+p.name)
    tests=sorted(s for s in files if s.endswith('.test.mjs'))
    check(MANDATORY.issubset(tests) and len(files)<=80,'Suites V2 manquantes ou inventaire anormal.')
    for name in files:
        p=root/name
        check(p.resolve()==root.resolve()/name and not p.is_symlink() and p.is_file() and p.stat().st_size<500000,
              'Fichier de test invalide : '+name)
        q=tmp/name
        q.parent.mkdir(parents=True,exist_ok=True)
        q.write_bytes(p.read_bytes())
    return tests

def test_result(rc,out,minimum):
    def count(k):
        hits=re.findall(r'^# '+k+r' (\d+)\s*$',out,re.M)
        return int(hits[0]) if len(hits)==1 else -1
    n=count('tests')
    passed=rc==0 and n>=minimum and count('pass')==n and all(count(k)==0 for k in ('fail','cancelled','skipped','todo'))
    return passed,n


def run(root, project):
    from .project_runner import PREFIX
    check(approved(project), "Unexpected Node project")
    with tempfile.TemporaryDirectory() as d:
        tree = Path(d) / "tree"
        names = stage(Path(root), tree)
        # Keep every existing test in the task's base. New cases may be appended.
        from .project_workspace import git
        for name in MANDATORY:
            before = git(root, "show", "HEAD:" + name)
            if not before or not (tree / name).read_text(encoding="utf-8").strip().startswith(before):
                return dict(passed=False, reason="Existing tests changed: " + name)
        node = node_runtime(PREFIX, Path(d))
        rc, output = isolated(PREFIX, node, ["--test", "--test-reporter=tap", *names], tree)
    passed, n = test_result(rc, output, 68)
    return dict(passed=passed, count=n, steps=[dict(step=1, exit_code=rc, output=output)],
                infrastructure_error=rc in (124, 125, 126, 127, 137) or "bwrap:" in output)
