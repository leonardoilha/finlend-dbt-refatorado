# ADR-0011: Não adotar agora os prefixos de tipo nas colunas

- **Status:** Rejeitada para a entrega (pode ser reaberta)
- **Data:** 2026-12-07
- **Etapa do desafio:** transversal
- **Decisores:** Leonardo

## Contexto

O academy-dbt ([ADR-0002](0002-codestyle-academy-dbt.md)) usa prefixo por tipo em todas as
colunas: `sk_` (surrogate key em hash), `nk_` (chave natural), `fk_`, `dt_`, `nm_`, `ds_`,
`cd_`, `nr_`, `qt_`, `vl_`, `pc_` e `is_`. Adotar isso aqui renomearia quase todas as colunas
(por exemplo, `amount_cents` → `vl_amount_cents`, `transaction_id` → `nk_transaction`).

## Decisão

Manter os nomes atuais na entrega. Leonardo escolheu aplicar só formatação e estrutura.
Os nomes atuais já carregam o tipo por **sufixo**: `_id` (chave), `_cents` e `_brl` (valor e
unidade), `_utc` e `_brt` (tempo e fuso), `_date`, `_rate` e `is_` (booleano).

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Prefixos completos, como no academy-dbt | Renomeia colunas em todos os modelos, na camada semântica (`expr`, entidades, dimensões), nos testes, scripts, README, SEMANTIC_NOTES e nos resultados já conferidos. Alto risco de inconsistência na véspera da entrega, com pouco ganho para a avaliação |
| Surrogate keys em hash (`sk_`) | O grão de cada fato já tem chave natural única e estável (`transaction_id`, `settlement_id`); hash não acrescenta nada e exigiria `dbt_utils` |
| Só nos modelos novos | Dois padrões de nome no mesmo projeto é pior que qualquer um dos dois |

## Consequências

- **Positivas:** resultados e documentação continuam válidos sem revalidar.
- **Negativas:** o projeto diverge do academy-dbt na nomenclatura; quem vem daquele padrão
  precisa ler a convenção de sufixos no README.

## Critério de sucesso

Convenção de sufixos documentada no README e aplicada sem exceção nos marts.

## Definition of done

- [x] Decisão registrada.

## Plano de execução (se for reaberta)

1. [ ] Tabela de/para de todas as colunas.
2. [ ] Renomear marts e camada semântica no mesmo PR.
3. [ ] Rodar `provar_invariante.py` e `perguntas_semanticas.sh`; conferir que só os nomes mudaram.

## Suposições

> ⚠️ **Suposição:** o avaliador da Franq não exige uma convenção de nomes específica.

## Referências

- Decisão do Leonardo no thread do projeto (2026-12-07).
