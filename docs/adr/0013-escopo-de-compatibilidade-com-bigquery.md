# ADR-0013: Código executável só no DuckDB; BigQuery documentado

- **Status:** Proposta (aguardando escolha do Leonardo)
- **Data:** 2026-12-07
- **Etapa do desafio:** transversal (Partes 2 e 4)
- **Decisores:** Leonardo

## Contexto

O enunciado diz: "Escreva SQL que funcione no DuckDB e registre como ele ficaria no BigQuery
onde a diferença importar (particionamento, clustering, custo)". A produção da FinLend é
BigQuery, mas o ambiente de avaliação é DuckDB. Durante a discussão do ADR-0012 começamos a
transformar trechos de dialeto em macros com dispatch (`subtract_hours`), o que levanta a
pergunta: até onde portar?

Trechos que hoje só rodam no DuckDB: `arg_max`/`struct_pack` (`fct_transactions`) e
`date_trunc('week', x)` (`rpt_reference_dates`). Já portáveis: fuso (`to_business_tz`), marca
d'água (`subtract_hours`), chave do histórico (`dbt.hash`) e configs de partição e cluster.

## Decisão

O código precisa **rodar** no DuckDB; o BigQuery é **documentado** no README e nos configs
condicionados ao adaptador. As macros já feitas ficam (não custam nada no DuckDB). Não portar
o restante: o equivalente BigQuery de cada trecho fica escrito no README, com destaque para as
diferenças que mudam número sem dar erro.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Portar tudo com macros e dispatch | Escopo além do pedido. Sem um BigQuery para executar, o código portado fica sem teste e dá falsa segurança; aumenta o que o avaliador precisa revisar |
| Remover também as macros já feitas | Elas não custam nada e documentam a intenção no próprio código; o fuso é justamente onde os dialetos mais divergem |
| Manter dois projetos (DuckDB e BigQuery) | Duplicação garantida de divergência |

## Consequências

- **Positivas:** foco no que é avaliado; README registra as diferenças que importam.
- **Negativas:** levar para produção exige portar `arg_max` e `date_trunc` (registrado no README).

## Critério de sucesso

Todo trecho específico de dialeto tem o equivalente BigQuery escrito no README, e as
diferenças que mudam número em silêncio (semana começando no domingo) estão destacadas.

## Definition of done

- [x] README com o equivalente de cada trecho e a pegadinha da semana.
- [ ] Escolha do Leonardo registrada (muda o status para Aceita ou Rejeitada).

## Plano de execução

1. [x] Listar os trechos específicos do DuckDB.
2. [x] Documentar o equivalente BigQuery.
3. [ ] Se a escolha for portar tudo: macros `last_value_by` e `week_start` com dispatch.

## Suposições

> ⚠️ **Suposição:** o avaliador roda o projeto só no DuckDB, como o enunciado indica.

## Referências

- README, Parte 4 ("Como ficaria no BigQuery").
