"""Staged candidate; run from repository root.
Requires Python 3 and Node.js for syntax checks. Never overwrites live index.
Apply only after validating report permissions and quotation workflow.
"""
import hashlib, re, subprocess, sys, tempfile
from pathlib import Path
from html.parser import HTMLParser
src=Path(sys.argv[1] if len(sys.argv)>1 else "index.html")
data=src.read_bytes()
git_sha=hashlib.sha1(b"blob "+str(len(data)).encode()+b"\0"+data).hexdigest()
if git_sha!="348e155f4ef4ab052c9217e73207382e7fafb499":
    raise SystemExit("Unexpected source version: "+git_sha)
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/"index.html"
    p.write_bytes(data)
    subprocess.run([sys.executable,str(Path(__file__).with_name("ndacc_sql_integration_20261205.py").resolve()),str(p)],check=True)
    s=p.with_name("index.sql-integration.html").read_bytes().decode("utf-8")
    old="nd_pro_beta_branch_day_window_v165"
    if s.count(old)!=4: raise SystemExit("Unexpected report references")
    s=s.replace(old,"ndacc_report_day_window_v1")
    a=s.index("   async function openRecords(code,n,date,body)")
    b=s.index("   root.querySelector('[data-att-back]')",a)
    if "ndacc_attendance_records_scan_v107" not in s[a:b] or "window.nd123Gate" not in s[b:b+1000]:
        raise SystemExit("Unexpected attendance layout")
    s=s[:a]+s[b:]
    scripts=list(re.finditer(r"<script\b([^>]*)>([\s\S]*?)</script\s*>",s,re.I))
    if len(scripts)!=300: raise SystemExit("Unexpected script count")
    for i,m in enumerate(scripts):
        if re.search(r"\bsrc\s*=",m[1]): continue
        if re.search(r"""type\s*=\s*["'](?:application/json|application/ld\+json|module)""",m[1]): continue
        p=Path(d)/f"script-{i}.js"
        p.write_text(m[2],encoding="utf-8")
        subprocess.run(["node","--check",str(p)],check=True,capture_output=True)
    out=src.with_name("index.page-audit-candidate.html")
    with out.open("xb") as f: f.write(s.encode("utf-8"))
    print(out)
