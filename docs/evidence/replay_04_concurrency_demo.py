"""Replays sql/04_concurrency_demo.sql Part 0, Part A (two real sessions), Part B and Part C, statement by statement."""
import os, re, threading, time, pymysql
SRC = open(os.path.join(os.path.dirname(__file__), '..', '..', 'sql', '04_concurrency_demo.sql')).read()
def conn():
    return pymysql.connect(host=os.getenv('DB_HOST', '127.0.0.1'), user=os.getenv('DB_USER', 'festpass'), password=os.getenv('DB_PASSWORD', ''), database=os.getenv('DB_NAME', 'festpass'), autocommit=True)
def stmts(block):
    body = "\n".join(l for l in block.splitlines() if not l.strip().startswith('--'))
    body = re.sub(r";[ \t]*--[^\n]*", ";", body)
    body = re.sub(r"\)[ \t]+--[^\n]*", ")", body)
    return [s.strip() for s in body.split(';') if s.strip()]
def section(start, end):
    i = SRC.index(start); j = SRC.index(end, i) if end else len(SRC)
    return SRC[i:j]
def run(c, sql, show=True):
    with c.cursor() as cur:
        cur.execute(sql)
        rows = cur.fetchall() if cur.description else None
        if show and rows is not None: print('   ', [d[0] for d in cur.description], rows)
        return rows
t1, t2 = conn(), conn()
print('PART 0'); [run(t1, s) for s in stmts(section('-- PART 0', '-- WHAT GOES WRONG'))]
partA = section('-- PART A', '-- PART B')
steps = re.split(r'-- \[(Tab \d|any tab) · step (\d)\][^\n]*\n', partA)
blocks = {}
for k in range(1, len(steps), 3): blocks[int(steps[k+1])] = stmts(steps[k+2])
print('A step1 (tab1)'); [run(t1, s) for s in blocks[1]]
print('A step2 (tab2)'); *pre, lock = blocks[2]
[run(t2, s) for s in pre]
res = {}
th = threading.Thread(target=lambda: res.setdefault('r', run(t2, lock, show=False))); th.start(); time.sleep(1.5)
print('    tab2 FOR UPDATE blocked:', th.is_alive())
print('A step3 (tab1)'); [run(t1, s) for s in blocks[3]]
th.join(10); print('    tab2 FOR UPDATE returned after tab1 COMMIT:', not th.is_alive(), res.get('r'))
print('A step4 (tab2)'); [run(t2, s) for s in blocks[4]]
print('A step5'); [run(t1, s) for s in blocks[5]]
print('PART 0 again'); [run(t1, s) for s in stmts(section('-- PART 0', '-- WHAT GOES WRONG'))]
partB = section('-- PART B', '-- PART C')
b1, b2 = partB.split('-- [Tab 2]')
print('PART B tab1'); [run(t1, s) for s in stmts(b1.split('-- [Tab 1]')[1])]
print('PART B tab2'); [run(t2, s) for s in stmts(b2)]
print('PART C'); [run(t1, s) for s in stmts(section('-- PART C', None))]
for bad in ("DELETE FROM Invoices WHERE invoice_id = @inv", "UPDATE Invoices SET sequence_no = sequence_no + 1 WHERE invoice_id = @inv"):
    try: run(t1, bad); print('    NOT REFUSED:', bad)
    except pymysql.err.OperationalError as e: print('    refused:', e.args[0], e.args[1])
