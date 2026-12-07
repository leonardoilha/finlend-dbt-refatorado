"""Carrega um lote de dados no schema `raw` do DuckDB, simulando o ingestor da FinLend.

Uso:
    python scripts/carregar_lote.py 1          # carga inicial (recria o schema raw)
    python scripts/carregar_lote.py 2          # carga seguinte (append / overwrite)
    python scripts/carregar_lote.py 2 --db outro.duckdb

Semântica de carga de cada tabela (espelha o enunciado):
    transactions : append. Cada mudança de status chega como nova linha.
    settlements  : append. Uma linha por repasse (o staging deduplica por settlement_id
                   de forma defensiva, caso um repasse seja reenviado com paid_at preenchido).
    merchants    : overwrite. A tabela é sobrescrita a cada carga, sem histórico.

O script registra os lotes carregados em raw._cargas e recusa carregar o mesmo lote duas
vezes (um append duplicado quebraria a prova de equivalência da Parte 4). Carregar o
lote 1 sempre recomeça do zero.
"""
from __future__ import annotations

import argparse
import os
from pathlib import Path

import duckdb

RAIZ = Path(__file__).resolve().parent.parent
DADOS = RAIZ / "data"


def carregar(lote: int, db_path: str) -> None:
    pasta = DADOS / f"lote_{lote}"
    if not pasta.exists():
        raise SystemExit(f"Lote {lote} não encontrado em {pasta}")

    con = duckdb.connect(db_path)
    con.execute("create schema if not exists raw")
    con.execute(
        "create table if not exists raw._cargas (lote integer, carregado_em timestamptz default current_timestamp)"
    )
    ja_carregados = {r[0] for r in con.execute("select lote from raw._cargas").fetchall()}

    if lote != 1 and lote in ja_carregados:
        raise SystemExit(f"Lote {lote} já foi carregado em {db_path}. Recomece pelo lote 1.")

    tx = (pasta / "transactions.parquet").as_posix()
    st = (pasta / "settlements.parquet").as_posix()
    me = (pasta / "merchants.parquet").as_posix()

    if lote == 1:
        # Carga inicial: recria tudo.
        con.execute(f"create or replace table raw.transactions as select * from read_parquet('{tx}')")
        con.execute(f"create or replace table raw.settlements as select * from read_parquet('{st}')")
        con.execute("delete from raw._cargas")
    else:
        if 1 not in ja_carregados:
            raise SystemExit("Carregue o lote 1 antes dos lotes seguintes.")
        con.execute(f"insert into raw.transactions select * from read_parquet('{tx}')")
        con.execute(f"insert into raw.settlements select * from read_parquet('{st}')")

    # merchants é sempre sobrescrita.
    con.execute(f"create or replace table raw.merchants as select * from read_parquet('{me}')")
    con.execute("insert into raw._cargas (lote) values (?)", [lote])

    for tabela in ("transactions", "settlements", "merchants"):
        n = con.execute(f"select count(*) from raw.{tabela}").fetchone()[0]
        print(f"raw.{tabela:<13} {n:>7} linhas")
    con.close()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("lote", type=int, help="número do lote (1 ou 2)")
    parser.add_argument("--db", default=os.environ.get("DUCKDB_PATH", str(RAIZ / "finlend.duckdb")))
    args = parser.parse_args()
    carregar(args.lote, args.db)


if __name__ == "__main__":
    main()
