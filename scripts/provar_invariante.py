"""Prova reproduzível da invariante da Parte 4:

    incremental(lote 1 -> lote 2)  ==  full refresh(lote 1 + lote 2)

Monta dois bancos DuckDB independentes:

  A (incremental):  carrega lote 1 -> dbt build -> carrega lote 2 -> dbt build (incremental)
                    -> dbt build de novo sem dados novos (idempotência)
  B (full refresh): carrega lote 1 -> carrega lote 2 -> dbt build --full-refresh
  C (produção, ADR-0018): carrega lote 1 -> dbt build -> carrega lote 2
                    -> execução de 15 min (limit_merge_days, sem testes full_scan)
                    -> execução diária (sem limite, lookback cobrindo o intervalo)

Depois compara, linha a linha (EXCEPT ALL nos dois sentidos), todas as tabelas de marts.
Sai com código 1 se houver qualquer diferença.

Uso:
    python scripts/provar_invariante.py            # usa ./tmp_invariante/
    python scripts/provar_invariante.py --manter   # não apaga os bancos ao final
"""
from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

import duckdb

RAIZ = Path(__file__).resolve().parent.parent
PASTA = RAIZ / "tmp_invariante"
TABELAS = [
    "intermediate.int_transactions",
    "intermediate.int_transaction_status_history",
    "intermediate.int_settlements",
    "intermediate.int_merchants",
    "marts.fct_transactions",
    "marts.fct_settlements",
    "marts.dim_merchants",
    "marts.merchant_summary",
    "marts.fct_transaction_status_history",
]


def rodar(cmd: list[str], db: Path) -> None:
    env = {**os.environ, "DUCKDB_PATH": str(db), "DBT_PROFILES_DIR": str(RAIZ)}
    print(f"  $ {' '.join(cmd)}")
    r = subprocess.run(cmd, cwd=RAIZ, env=env, capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stdout[-4000:], r.stderr[-4000:])
        raise SystemExit(f"Falhou: {' '.join(cmd)}")


def carregar(lote: int, db: Path) -> None:
    rodar([sys.executable, "scripts/carregar_lote.py", str(lote), "--db", str(db)], db)


def achar_dbt() -> str:
    # Primeiro o dbt do mesmo ambiente do Python (funciona sem ativar o venv, inclusive no
    # Windows, onde fica em Scripts/dbt.exe); depois o do PATH.
    pasta = Path(sys.executable).parent
    for nome in ("dbt", "dbt.exe"):
        if (pasta / nome).exists():
            return str(pasta / nome)
    return shutil.which("dbt") or "dbt"


def dbt(args: list[str], db: Path, excluir: tuple[str, ...] = ()) -> None:
    # --exclude tag:legacy por segurança; os testes rodam junto (build).
    # --target-path separado: não sobrescreve target/ do projeto (o MetricFlow lê o
    # semantic_manifest.json de lá e passaria a apontar para os bancos temporários).
    rodar(
        [achar_dbt(), *args, "--exclude", "tag:legacy", *excluir, "--quiet", "--target-path", str(PASTA / "target")],
        db,
    )


def snapshot_fct(db: Path) -> dict:
    con = duckdb.connect(str(db), read_only=True)
    out = con.execute(
        "select count(*), max(_last_ingested_at), sum(net_amount_cents) from marts.fct_transactions"
    ).fetchone()
    con.close()
    return {"linhas": out[0], "max_ingested": out[1], "net_cents": out[2]}


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manter", action="store_true")
    args = parser.parse_args()

    shutil.rmtree(PASTA, ignore_errors=True)
    PASTA.mkdir()
    db_a, db_b = PASTA / "incremental.duckdb", PASTA / "full_refresh.duckdb"
    db_c = PASTA / "producao.duckdb"

    print("A) incremental")
    carregar(1, db_a)
    dbt(["build"], db_a)
    antes = snapshot_fct(db_a)
    carregar(2, db_a)
    dbt(["build"], db_a)  # fct_transactions roda em modo incremental
    depois = snapshot_fct(db_a)
    dbt(["build"], db_a)  # sem dados novos: tem que ser no-op
    idempotente = snapshot_fct(db_a)

    print("B) full refresh")
    carregar(1, db_b)
    carregar(2, db_b)
    dbt(["build", "--full-refresh"], db_b)

    print("C) produção: execução de 15 min com limite de partições + execução diária")
    carregar(1, db_c)
    dbt(["build"], db_c)
    carregar(2, db_c)
    # "Hoje" fixo no fim do lote 2. Em produção o limite é 35 dias, mas nenhuma transação do
    # lote 2 com mais de 35 dias recebe mudança; a simulação usa 10 dias para exercitar o
    # caminho do adiamento. O lote 2 cobre ~5 dias de ingestão, então a "diária" da simulação
    # usa lookback de 7 dias (em produção, 27h: 24h entre diárias + 3h de margem).
    limite = '{"limit_merge_days": 10, "business_today": "2026-11-25"}'
    dbt(["build", "--vars", limite], db_c, excluir=("tag:full_scan",))
    con_c = duckdb.connect(str(db_c), read_only=True)
    adiadas = con_c.execute(
        """
        select count(*) from intermediate.int_transactions i
        left join marts.fct_transactions f using (transaction_id)
        where f.transaction_id is null or f._last_ingested_at <> i._last_ingested_at
            or coalesce(f.settlement_id, '') <> coalesce(i.settlement_id, '')
        """
    ).fetchone()[0]
    con_c.close()
    dbt(["build", "--vars", '{"incremental_lookback_hours": 168}'], db_c)

    print("\nComparação (linhas só em A / só em B):")
    con = duckdb.connect()
    con.execute(f"attach '{db_a}' as a (read_only)")
    con.execute(f"attach '{db_b}' as b (read_only)")
    ok = True
    for t in TABELAS:
        n_a = con.execute(f"select count(*) from a.{t}").fetchone()[0]
        n_b = con.execute(f"select count(*) from b.{t}").fetchone()[0]
        so_a = con.execute(f"select count(*) from (select * from a.{t} except all select * from b.{t})").fetchone()[0]
        so_b = con.execute(f"select count(*) from (select * from b.{t} except all select * from a.{t})").fetchone()[0]
        status = "OK" if so_a == so_b == 0 and n_a == n_b else "DIFERENTE"
        ok &= status == "OK"
        print(f"  {t:<34} A={n_a:>6}  B={n_b:>6}  só_A={so_a:>4}  só_B={so_b:>4}  {status}")

    print("\nComparação C (produção) x B (full refresh):")
    con.execute(f"attach '{db_c}' as c (read_only)")
    for t in TABELAS:
        so_c = con.execute(f"select count(*) from (select * from c.{t} except all select * from b.{t})").fetchone()[0]
        so_b = con.execute(f"select count(*) from (select * from b.{t} except all select * from c.{t})").fetchone()[0]
        status = "OK" if so_c == so_b == 0 else "DIFERENTE"
        ok &= status == "OK"
        print(f"  {t:<34} só_C={so_c:>4}  só_B={so_b:>4}  {status}")
    print(f"Transações adiadas pela execução de 15 min (limite de 10 dias na simulação) e aplicadas pela diária: {adiadas}")

    # Quantas transações o incremental reescreveu (as afetadas pelo lote 2).
    reescritas = con.execute(
        "select count(*) from a.marts.fct_transactions where _last_ingested_at > ? or _settlement_ingested_at > ?",
        [antes["max_ingested"], antes["max_ingested"]],
    ).fetchone()[0]
    print(f"\nfct_transactions: {antes['linhas']} linhas após lote 1 -> {depois['linhas']} após lote 2")
    print(f"Transações tocadas pelo lote 2 (novas, alteradas ou com repasse novo): {reescritas}")
    print(f"Segunda execução sem dados novos idêntica à anterior: {idempotente == depois}")
    ok &= idempotente == depois

    if not args.manter:
        con.close()
        shutil.rmtree(PASTA, ignore_errors=True)

    print("\nINVARIANTE OK" if ok else "\nINVARIANTE VIOLADA")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
