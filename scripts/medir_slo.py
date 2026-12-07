"""Mede os indicadores do SLO do near real time (ADR-0018).

1. Duração das execuções: lê um ou mais run_results.json (um por execução) e calcula o p95
   e a fração de execuções dentro da meta (padrão: 15 min). Na dbt Cloud a mesma conta sai
   da Admin API (duração de cada run do job "15 min").
2. Defasagem do dbt: max(_ingested_at) do raw - max(_last_ingested_at) do fato, em minutos.
   É a parte do atraso que é nossa; o atraso do ingestor (evento -> raw) fica de fora.

Uso:
    python scripts/medir_slo.py --runs historico/*.json          # duração (p95)
    python scripts/medir_slo.py --db finlend.duckdb               # defasagem agora
    python scripts/medir_slo.py --runs target/run_results.json --db finlend.duckdb

Sai com 1 se algum indicador medido estiver fora da meta.
"""
from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path

META_DURACAO_MIN = 15
META_DEFASAGEM_MIN = 15
PERCENTIL = 0.95


def percentil(valores: list[float], p: float) -> float:
    ordenados = sorted(valores)
    if not ordenados:
        return float("nan")
    k = (len(ordenados) - 1) * p
    baixo, alto = math.floor(k), math.ceil(k)
    return ordenados[baixo] + (ordenados[alto] - ordenados[baixo]) * (k - baixo)


def medir_duracao(arquivos: list[Path], meta_min: float) -> bool:
    duracoes = [json.loads(a.read_text(encoding="utf-8"))["elapsed_time"] / 60 for a in arquivos]
    p95 = percentil(duracoes, PERCENTIL)
    dentro = sum(d <= meta_min for d in duracoes) / len(duracoes)
    ok = dentro >= PERCENTIL
    print(f"Duração: {len(duracoes)} execução(ões), p95 = {p95:.2f} min, "
          f"{dentro:.1%} dentro de {meta_min:g} min (meta: 95%) -> {'OK' if ok else 'FORA'}")
    return ok


def medir_defasagem(db: Path, meta_min: float) -> bool:
    import duckdb

    con = duckdb.connect(str(db), read_only=True)
    raw, int_, fct = con.execute(
        """
        select
            (select max(_ingested_at) from raw.transactions)
            , (select max(_last_ingested_at) from intermediate.int_transactions)
            , (select max(_last_ingested_at) from marts.fct_transactions)
        """
    ).fetchone()
    con.close()
    defasagem = (raw - fct).total_seconds() / 60
    ok = defasagem <= meta_min
    print(f"Defasagem do dbt: raw até {raw}, int até {int_}, fato até {fct} -> "
          f"{defasagem:.1f} min (meta: {meta_min:g} min) -> {'OK' if ok else 'FORA'}")
    return ok


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--runs", nargs="*", type=Path, default=[], help="run_results.json de cada execução")
    parser.add_argument("--db", type=Path, help="banco DuckDB para medir a defasagem")
    parser.add_argument("--meta-duracao", type=float, default=META_DURACAO_MIN)
    parser.add_argument("--meta-defasagem", type=float, default=META_DEFASAGEM_MIN)
    args = parser.parse_args()
    if not args.runs and not args.db:
        parser.error("informe --runs e/ou --db")

    ok = True
    if args.runs:
        ok &= medir_duracao(args.runs, args.meta_duracao)
    if args.db:
        ok &= medir_defasagem(args.db, args.meta_defasagem)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
