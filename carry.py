"""Turn the page's decisions document (mapdec/all, saved to a file) into spd/in/decisions.csv in the bucket. Usage: python3 carry.py <file.json>"""
import csv, io, json, os, subprocess, sys
d = json.load(open(sys.argv[1])); d = d.get('data', d).get('d', {}) if isinstance(d, dict) else {}
buf = io.StringIO(); w = csv.writer(buf, quoting=csv.QUOTE_ALL); w.writerow(['id', 'decision', 'decided_at'])
for i, v in sorted(d.items()):
    if isinstance(v, dict) and v.get('decision') in ('approve', 'decline'): w.writerow([i, v['decision'], v.get('decided_at', '')])
out = '/tmp/spd_decisions.csv'; open(out, 'w').write(buf.getvalue()); print(buf.getvalue())
env = dict(os.environ, CLOUDSDK_PYTHON=os.path.expanduser('~/.local/share/uv/python/cpython-3.11-macos-aarch64-none/bin/python3.11'), PYTHONWARNINGS='ignore')
subprocess.run([os.path.expanduser('~/google-cloud-sdk/bin/gcloud'), 'storage', 'cp', out, 'gs://snorkel-supply-allocations-mirror/spd/in/decisions.csv'], check=True, env=env)
