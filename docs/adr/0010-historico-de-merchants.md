# ADR-0010: Merchants como SCD tipo 1 agora, snapshot (SCD 2) depois

- **Status:** Aceita (SCD 1). SCD 2: Proposta
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 2 (problema 8) e Parte 4
- **Decisores:** Leonardo

## Contexto

`raw.merchants` é sobrescrita a cada carga, sem histórico. No lote 2, 3 merchants mudam de
nome (ganham o sufixo "Express"). O legado agrupava por nome (`group by merchant_name`), o que
divide um merchant em dois quando o nome muda.

## Decisão

`dim_merchants` é SCD 1 (estado atual), materializada como tabela e reconstruída a cada
execução. O fato guarda só `merchant_id`; o nome vem sempre da dimensão. Para histórico,
propõe-se um `snapshot` dbt (estratégia `check` em `trade_name`, `legal_name`, `mcc_code`) a
partir de agora, já que o passado não pode ser recuperado.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Nome desnormalizado no fato | Quebra a invariante da Parte 4 (1.141 linhas divergentes) e congela nomes velhos |
| SCD 2 reconstruído dos lotes | A fonte não guarda histórico; só daria para "inventar" a data de troca com base no lote |
| Agrupar por nome (legado) | Divide o merchant quando o nome muda |

## Consequências

- **Positivas:** invariante preservada; relatórios sempre com o nome atual.
- **Negativas:** não responde "como o merchant se chamava em setembro".

## Critério de sucesso

`dim_merchants` com `merchant_id` único; `merchant_summary` com 20 linhas nos dois cenários da
prova da invariante.

## Definition of done

- [x] SCD 1 + relacionamento fato → dimensão testado.
- [ ] Snapshot SCD 2 (quando houver demanda por histórico).

## Plano de execução

1. [x] Dimensão SCD 1.
2. [ ] `snapshots/snap_merchants.sql` com `check_cols`, rodando na execução diária.

## Suposições

> ⚠️ **Suposição:** ninguém precisa hoje do nome histórico do merchant.

## Referências

- `models/marts/dim_merchants.sql`.
