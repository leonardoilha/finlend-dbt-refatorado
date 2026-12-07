"""Mostra que o revenue_report legado muda de resultado só com a ordem física das linhas.

Cria um banco temporário com o lote 1, reescreve raw.transactions em outra ordem
(ORDER BY updated_at DESC) e roda os modelos legados de novo. Mesmos dados, outro total.
"""
import os, shutil, subprocess, sys, tempfile
from pathlib import Path
import duckdb

RAIZ = Path(__file__).resolve().parent.parent

def total(db, ordem_sql=None):
    env = {**os.environ, "DUCKDB_PATH": db, "DBT_PROFILES_DIR": str(RAIZ)}
    subprocess.run([sys.executable, "scripts/carregar_lote.py", "1", "--db", db], cwd=RAIZ, env=env, check=True, capture_output=True)
    if ordem_sql:
        con = duckdb.connect(db)
        con.execute(f"create or replace table raw.transactions as select * from raw.transactions order by {ordem_sql}")
        con.close()
    subprocess.run([shutil.which("dbt") or "dbt", "run", "-s", "tag:legacy", "--vars", "{enable_legacy: true}", "--quiet"],
                   cwd=RAIZ, env=env, check=True)
    con = duckdb.connect(db, read_only=True)
    r = con.execute("""select round(sum(revenue_impact), 2), count(*) filter (where status = 'chargeback')
                       from legacy.legacy_revenue_report""").fetchone()
    con.close()
    return r

with tempfile.TemporaryDirectory() as d:
    a = total(f"{d}/a.duckdb")
    b = total(f"{d}/b.duckdb", "updated_at desc")
print(f"Ordem original      : receita = R$ {a[0]:>12,.2f}  chargebacks = {a[1]}")
print(f"Ordem updated_at desc: receita = R$ {b[0]:>12,.2f}  chargebacks = {b[1]}")
