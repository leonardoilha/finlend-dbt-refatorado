# ADR-0009: CI com `dbt build` e prova da invariante em cada PR

- **Status:** Aceita (workflow em `.github/workflows/ci.yml`)
- **Data:** 2026-12-07
- **Etapa do desafio:** transversal (protege as Partes 2, 3 e 4)
- **Decisores:** Leonardo

## Contexto

As três garantias principais do projeto (testes de negócio, invariante incremental e
resultados das 5 perguntas) só valem se forem reexecutadas a cada mudança. Hoje dependem de
alguém lembrar de rodar os scripts. A refatoração de estilo deste PR
([ADR-0002](0002-codestyle-academy-dbt.md)) é um bom exemplo de mudança que poderia quebrar a
invariante sem ninguém perceber.

## Decisão

Um workflow do GitHub Actions roda em cada push e PR:

1. Instala `requirements.txt` (versões fixadas).
2. Carrega o lote 1 e roda `dbt build` (falha com qualquer teste `error`).
3. Roda `scripts/provar_invariante.py` (sai com código 1 se incremental ≠ full refresh).

Tudo em DuckDB, sem segredo nem conta em nuvem.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Sem CI, rodar à mão | É o estado atual; depende de disciplina |
| dbt Cloud CI (slim CI com `state:modified+`) | É o alvo em produção com BigQuery, mas exige conta e conexão. Aqui o projeto inteiro roda em segundos, então slim CI não traz ganho |
| Pre-commit com SQLFluff | Útil para estilo, mas não protege números. Fica como próximo passo |
| Rodar também as 5 perguntas e comparar `resultados/` | Bom, mas o MetricFlow imprime cabeçalhos e avisos que mudam entre versões; comparar texto gera falso alarme. Próximo passo: comparar só os números |

## Consequências

- **Positivas:** um PR que quebra a invariante fica vermelho antes do merge.
- **Negativas:** alguns minutos de Actions por push (projeto pequeno, custo irrelevante).

## Critério de sucesso

O workflow passa na branch deste PR e falha se a invariante for quebrada de propósito (por
exemplo, trocar `arg_max` por `any_value`).

## Definition of done

- [x] `.github/workflows/ci.yml` com build + invariante.
- [ ] Primeira execução verde no PR.
- [ ] Proteção da `main` exigindo o check (configuração do repositório, feita pelo Leonardo).

## Plano de execução

1. [x] Escrever o workflow.
2. [ ] Conferir a execução no PR.
3. [ ] Próximos passos: SQLFluff, comparação numérica das 5 perguntas.

## Suposições

> ⚠️ **Suposição:** o repositório tem GitHub Actions habilitado.

## Referências

- `scripts/provar_invariante.py`, `.github/workflows/ci.yml`.
