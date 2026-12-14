# /// script
# dependencies = ["pandas","pytz"]
# ///
"""Run a ;-terminated SQL file statement by statement through the Snowflake daemon (for testing by hand)."""
import sys, os, re
sys.path.insert(0, os.path.expanduser('~'))
import sfconn, pandas as pd
pd.set_option('display.width', 250, 'display.max_rows', 200, 'display.max_colwidth', 110, 'display.max_columns', 30)
txt = re.sub(r'^\s*--.*$', '', open(sys.argv[1]).read(), flags=re.M)
for st in [s.strip() for s in re.split(r';\s*\n', txt + '\n') if s.strip()]:
    df = sfconn.query(st)
    if len(sys.argv) > 2 or st.lower().startswith('select'): print(df.to_string(index=False)[:3000])
print('OK', sys.argv[1])
