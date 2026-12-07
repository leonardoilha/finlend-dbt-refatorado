"""Reconciliação semanal do incremental (ADR-0016).

1. Roda só os testes com a tag `reconciliation` (recálculo completo a partir da fonte,
   comparado com o estado salvo pelos modelos incrementais).
2. Se algum teste devolver linhas, faz o full refresh SÓ da cadeia afetada:
       reconcile_int_transactions_with_source   -> int_transactions+
       reconcile_status_history_with_source     -> int_transaction_status_history+
       reconcile_fct_transactions_with_int      -> fct_transactions+
       reconcile_fct_status_history_with_int    -> fct_transaction_status_history+
3. Roda os testes de novo para confirmar que zerou.

Sai com 0 se terminar reconciliado (com ou sem correção) e 1 se ainda houver divergência.
Em produção roda na cadência semanal do orquestrador (ADR-0008), com o mesmo lock da
execução de 15 min para não disputar o MERGE.

Uso:
    python scripts/reconciliar.py              # testa e corrige
    python scripts/reconciliar.py --so-testar  # só relata, não faz full refresh
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from provar_invariante import achar_dbt  # noqa: E402

RAIZ = Path(__file__).resolve().parent.parent

# Teste de reconciliação -> seleção do full refresh que corrige o que ele pega.
CORRECOES = {
    "reconcile_int_transactions_with_source": "int_transactions+",
    "reconcile_status_history_with_source": "int_transaction_status_history+",
    "reconcile_fct_transactions_with_int": "fct_transactions+",
    "reconcile_fct_status_history_with_int": "fct_transaction_status_history+",
}


def dbt(args: list[str]) -> None:
    env = {**os.environ, "DBT_PROFILES_DIR": os.environ.get("DBT_PROFILES_DIR", str(RAIZ))}
    cmd = [achar_dbt(), *args, "--exclude", "tag:legacy", "--quiet"]
    print(f"  $ dbt {' '.join(args)}")
    # Teste com severidade warn não muda o código de saída; o resultado vem do run_results.
    r = subprocess.run(cmd, cwd=RAIZ, env=env, capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stdout[-4000:], r.stderr[-4000:])
        raise SystemExit(f"Falhou: dbt {' '.join(args)}")


def testar() -> dict[str, int]:
    """Roda os testes de reconciliação e devolve {teste: linhas divergentes}."""
    dbt(["test", "--select", "tag:reconciliation"])
    resultados = json.loads((RAIZ / "target" / "run_results.json").read_text(encoding="utf-8"))
    divergencias = {}
    for r in resultados["results"]:
        nome = r["unique_id"].split(".")[2]
        divergencias[nome] = int(r.get("failures") or 0)
        print(f"    {nome:<42} {divergencias[nome]:>6} divergência(s)")
    return divergencias


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--so-testar", action="store_true", help="só relata, não corrige")
    args = parser.parse_args()

    print("1) Reconciliação")
    antes = testar()
    afetados = sorted({CORRECOES[t] for t, n in antes.items() if n > 0 and t in CORRECOES})
    # int_transactions+ já inclui fct_transactions+.
    if "int_transactions+" in afetados and "fct_transactions+" in afetados:
        afetados.remove("fct_transactions+")

    if not afetados:
        print("\nRECONCILIADO: estado incremental igual ao recálculo da fonte. Nada a fazer.")
        sys.exit(0)

    if args.so_testar:
        print(f"\nDIVERGENTE. Correção sugerida: dbt build --full-refresh --select {' '.join(afetados)}")
        sys.exit(1)

    print("\n2) Full refresh da cadeia afetada")
    dbt(["build", "--full-refresh", "--select", *afetados])

    print("\n3) Reconciliação depois da correção")
    depois = testar()
    ok = all(n == 0 for n in depois.values())
    print("\nRECONCILIADO DEPOIS DO FULL REFRESH" if ok else "\nAINDA DIVERGENTE: investigar a fonte")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
