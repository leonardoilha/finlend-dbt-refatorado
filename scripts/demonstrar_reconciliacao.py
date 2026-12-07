"""Demonstra a reconciliação do incremental (ADR-0016) com uma linha perdida de propósito.

Cenário: depois da carga do lote 1, chega um backfill com o estorno de uma transação
capturada, mas gravado com o _ingested_at ORIGINAL, 5 horas antes da marca d'água. Como a
margem é de 3 horas, o incremental não vê essa linha.

  1. lote 1 -> dbt build
  2. injeta o estorno com _ingested_at = marca d'água - 5h
  3. lote 2 -> dbt run (incremental): o estorno fica de fora
  4. scripts/reconciliar.py: os testes acusam, o full refresh da cadeia corrige

Uso: python scripts/demonstrar_reconciliacao.py
"""
from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

import duckdb

sys.path.insert(0, str(Path(__file__).resolve().parent))
from provar_invariante import achar_dbt  # noqa: E402

RAIZ = Path(__file__).resolve().parent.parent
PASTA = RAIZ / "tmp_reconciliacao"
DB = PASTA / "demo.duckdb"
ENV = {**os.environ, "DUCKDB_PATH": str(DB), "DBT_PROFILES_DIR": str(RAIZ)}


def rodar(cmd: list[str], aceitar_erro: bool = False) -> int:
    print(f"  $ {' '.join(Path(c).name if i == 0 else c for i, c in enumerate(cmd))}")
    r = subprocess.run(cmd, cwd=RAIZ, env=ENV, capture_output=True, text=True)
    if r.returncode != 0 and not aceitar_erro:
        print(r.stdout[-4000:], r.stderr[-4000:])
        raise SystemExit("Falhou")
    return r.returncode


def estado(transaction_id: str) -> tuple:
    con = duckdb.connect(str(DB), read_only=True)
    linha = con.execute(
        "select current_status, refunded_at_utc from intermediate.int_transactions where transaction_id = ?",
        [transaction_id],
    ).fetchone()
    con.close()
    return linha


def main() -> None:
    shutil.rmtree(PASTA, ignore_errors=True)
    PASTA.mkdir()
    dbt = achar_dbt()

    print("1) Lote 1 e build")
    rodar([sys.executable, "scripts/carregar_lote.py", "1", "--db", str(DB)])
    rodar([dbt, "build", "--exclude", "tag:legacy", "--quiet"])

    print("\n2) Backfill com _ingested_at antigo (marca d'água - 5h)")
    con = duckdb.connect(str(DB))
    tx, marca = con.execute(
        """
        select transaction_id, (select max(_last_ingested_at) from intermediate.int_transactions)
        from intermediate.int_transactions
        where current_status = 'captured'
        order by transaction_id
        limit 1
        """
    ).fetchone()
    con.execute(
        """
        insert into raw.transactions
        select
            transaction_id, merchant_id, customer_id, amount_cents, 'refunded' as status,
            payment_method, created_at, updated_at + interval 1 hour as updated_at, metadata,
            ?::timestamp - interval 5 hour as _ingested_at
        from raw.transactions
        where transaction_id = ? and lower(status) = 'captured'
        order by updated_at desc
        limit 1
        """,
        [marca, tx],
    )
    con.close()
    print(f"  estorno de {tx} gravado com _ingested_at = {marca} - 5h")

    print("\n3) Lote 2 e execução incremental")
    rodar([sys.executable, "scripts/carregar_lote.py", "2", "--db", str(DB)])
    rodar([dbt, "run", "--exclude", "tag:legacy", "--quiet"])
    print(f"  estado salvo de {tx}: {estado(tx)}  <- o estorno ficou de fora")

    print("\n4) Reconciliação")
    resultado = subprocess.run(
        [sys.executable, "scripts/reconciliar.py"], cwd=RAIZ, env=ENV, capture_output=True, text=True
    )
    print(resultado.stdout)
    print(f"  estado salvo de {tx} depois: {estado(tx)}")

    shutil.rmtree(PASTA, ignore_errors=True)


if __name__ == "__main__":
    main()
