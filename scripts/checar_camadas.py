"""Confere a arquitetura medalhão (ADR-0019) no manifest do dbt.

Regras (cada modelo só lê da própria camada ou da camada logo abaixo):
    bronze (models/staging)       -> sources ou bronze (a ponte stg_settlement_transactions
                                     reaproveita a deduplicação de stg_settlements)
    prata  (models/intermediate)  -> bronze ou prata
    ouro   (models/marts)         -> prata ou ouro (nunca staging nem source direto)

models/utils (time spine) e models/legacy ficam de fora.

Uso (depois de `dbt parse` ou `dbt build`, que gravam target/manifest.json):
    python scripts/checar_camadas.py
Sai com 1 e lista as violações se alguma regra for quebrada.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent

CAMADAS = {"staging": "bronze", "intermediate": "prata", "marts": "ouro"}
PERMITIDO = {
    "bronze": {"source", "bronze"},
    "prata": {"bronze", "prata"},
    "ouro": {"prata", "ouro"},
}


def camada(no: dict) -> str | None:
    if no["resource_type"] == "source":
        return "source"
    pasta = Path(no["original_file_path"]).parts[1] if no["resource_type"] == "model" else None
    return CAMADAS.get(pasta)


def main() -> int:
    manifest = json.loads((RAIZ / "target" / "manifest.json").read_text(encoding="utf-8"))
    nos = {**manifest["nodes"], **manifest["sources"]}
    violacoes = []
    contagem = {}
    for uid, no in manifest["nodes"].items():
        if no["resource_type"] != "model":
            continue
        minha = camada(no)
        if minha is None:
            continue
        contagem[minha] = contagem.get(minha, 0) + 1
        for pai in no["depends_on"]["nodes"]:
            camada_pai = camada(nos[pai]) if pai in nos else None
            if camada_pai not in PERMITIDO[minha]:
                violacoes.append(f"{no['name']} ({minha}) lê {pai.split('.')[-1]} ({camada_pai})")

    print("Modelos por camada:", ", ".join(f"{k}={v}" for k, v in sorted(contagem.items())))
    if violacoes:
        print("Violações da arquitetura medalhão (ADR-0019):")
        for v in violacoes:
            print("  -", v)
        return 1
    print("OK: ouro só lê prata/ouro, prata só lê bronze/prata, bronze só lê sources/bronze.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
