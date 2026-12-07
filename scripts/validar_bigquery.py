"""Compila o projeto para BigQuery SEM conexão e valida o SQL gerado (ADR-0013).

O projeto roda no DuckDB; a produção da FinLend é BigQuery. Este script garante que todo o
SQL compilado para o adaptador bigquery:
  1. é sintaticamente válido no dialeto BigQuery (parser do sqlglot);
  2. não contém funções ou sintaxe que só existem no DuckDB.

Compila nos modos do incremental (primeira carga, execução incremental e execução de 15 min
com limite de partições, ADR-0018), porque o Jinja gera SQLs diferentes em cada um.

Sem credenciais: a conexão do dbt-bigquery é substituída por uma falsa. Por isso o script
NÃO executa nada no BigQuery; tipos e funções só seriam conferidos de verdade executando.

Uso (ambiente separado, para não misturar adaptadores):
    pip install -r requirements-bigquery.txt
    python scripts/validar_bigquery.py
"""
from __future__ import annotations

import re
import sys
import tempfile
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent

# Tokens que só existem no DuckDB (comentários SQL são ignorados na busca).
PROIBIDOS = {
    r"\barg_max\s*\(": "arg_max (usar a macro arg_max_by)",
    r"\bstruct_pack\s*\(": "struct_pack",
    r"\bjson_extract_string\s*\(": "json_extract_string (usar json_text)",
    r"\blen\s*\(": "len (usar array_size)",
    r"\bgenerate_series\s*\(": "generate_series (usar day_spine)",
    r"::": "cast com ::",
    r"\bfilter\s*\(\s*where": "agregação com filter (where ...)",
    r"\bas\s+varchar\b": "varchar",
    r"\bdouble\b": "double",
    r"interval\s+'\d+\s*\w+'": "interval com unidade entre aspas (usar subtract_hours)",
    r"date_trunc\s*\(\s*'": "date_trunc('parte', ...) (usar period_start)",
    r"\bunion\s*(?!all|distinct)\b\s*$": "union sem all/distinct",
    r"\bexcept\s*$": "except sem distinct",
    r"(?:,|\bselect)\s*unnest\s*\(": "unnest na lista do select (usar cross_join_unnest)",
}

PROFILE = """finlend:
  target: bq
  outputs:
    bq:
      type: bigquery
      method: oauth
      project: compilacao-sem-conexao
      dataset: analytics
      threads: 1
"""


def preparar_adaptador(modo: str) -> None:
    """Troca a conexão e a introspecção do dbt-bigquery por versões falsas."""
    from dbt.adapters.bigquery.connections import BigQueryConnectionManager
    from dbt.adapters.bigquery.impl import BigQueryAdapter
    from dbt.adapters.bigquery.relation import BigQueryRelation

    class HandleFalso:
        def close(self) -> None:
            pass

    def abrir(cls, connection):
        connection.handle = HandleFalso()
        connection.state = "open"
        return connection

    def get_relation(self, database, schema, identifier, *args, **kwargs):
        # No modo incremental a tabela "já existe", então is_incremental() é verdadeiro.
        if modo.startswith("incremental"):
            return BigQueryRelation.create(
                database=database, schema=schema, identifier=identifier, type="table"
            )
        return None

    BigQueryConnectionManager.open = classmethod(abrir)
    BigQueryAdapter.get_relation = get_relation
    BigQueryAdapter.list_relations_without_caching = lambda self, schema_relation: []


def sem_comentarios(sql: str) -> str:
    sql = re.sub(r"/\*.*?\*/", "", sql, flags=re.S)
    return re.sub(r"--[^\n]*", "", sql)


def validar(modo: str, pasta: Path) -> int:
    import sqlglot
    from dbt.cli.main import dbtRunner

    preparar_adaptador(modo)
    perfis = pasta / "profiles"
    perfis.mkdir(parents=True, exist_ok=True)
    (perfis / "profiles.yml").write_text(PROFILE)
    alvo = pasta / f"target_{modo}"

    res = dbtRunner().invoke([
        "compile", "--project-dir", str(RAIZ), "--profiles-dir", str(perfis),
        "--target-path", str(alvo), "--no-populate-cache",
        "--exclude", "tag:legacy", "--quiet",
        *(["--vars", "{limit_merge_days: 35}"] if modo == "incremental_limite" else []),
    ])
    if not res.success:
        print(f"[{modo}] compilação falhou: {res.exception}")
        return 1

    erros = 0
    arquivos = sorted((alvo / "compiled").rglob("*.sql"))
    arquivos = [a for a in arquivos if "analyses" not in a.parts]
    for arq in arquivos:
        nome = arq.relative_to(alvo / "compiled")
        sql = arq.read_text()
        try:
            sqlglot.parse_one(sql, read="bigquery", error_level=sqlglot.ErrorLevel.RAISE)
        except Exception as e:  # noqa: BLE001
            erros += 1
            print(f"[{modo}] sintaxe inválida em {nome}: {str(e)[:300]}")
        limpo = sem_comentarios(sql)
        for padrao, descricao in PROIBIDOS.items():
            if re.search(padrao, limpo, flags=re.I | re.M):
                erros += 1
                print(f"[{modo}] {nome}: {descricao}")
    print(f"[{modo}] {len(arquivos)} arquivos compilados, {erros} problema(s)")
    return 1 if erros else 0


def main() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        falhas = sum(validar(modo, Path(tmp)) for modo in ("full", "incremental", "incremental_limite"))
    if falhas:
        raise SystemExit("SQL BigQuery com problemas")
    print("\nBIGQUERY OK (sintaxe e dialeto; nada foi executado no BigQuery)")


if __name__ == "__main__":
    sys.exit(main())
