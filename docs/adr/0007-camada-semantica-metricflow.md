# ADR-0007: Camada semântica em MetricFlow, com definições explícitas de métrica

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 3
- **Decisores:** Leonardo

## Contexto

O produto quer que um agente de IA responda 5 perguntas de negócio sem SQL livre. O enunciado
permite Cube ou dbt Semantic Layer / MetricFlow e pede medidas com filtros explícitos, tempo
principal com fuso, grão e joins, a consulta, o SQL gerado e o resultado de cada pergunta.

## Decisão

1. **MetricFlow** dentro do próprio projeto dbt (`semantic/`), rodando no DuckDB.
2. Semantic models sobre os marts refatorados: `transactions`, `settlements`, `merchants` e
   `reference_dates` (relógio). Joins só fato → dimensão.
3. Definições de negócio explícitas nas métricas:
   - **Volume** = transações capturadas alguma vez (`is_captured`), incluindo as depois estornadas.
   - **Taxa de chargeback** = ratio de somas, **por coorte** (data da venda): numerador e
     denominador falam das mesmas transações. A versão por data do evento existe como
     `chargebacks_registered`.
   - **Estornos de hoje** usam o tempo do estorno (`refunded_at_brt`), não o da venda.
   - **Clientes únicos** = `count distinct`, com aviso de que não soma entre merchants.
4. `meta.llm_hint` nos YAMLs para orientar a escolha de coluna e filtro.
5. Ordenação determinística nas consultas com empate (`--order -chargeback_rate,merchant`).

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Cube | Exige servidor (Docker) e conexão própria; o SQL gerado e os resultados ficariam mais difíceis de reproduzir para o avaliador. Seria a escolha se houvesse API/MCP para o agente já em produção |
| Taxa de chargeback por data do evento | Numerador (chargebacks registrados no trimestre) e denominador (vendas do trimestre) falariam de transações diferentes; um merchant com vendas antigas contestadas agora pareceria pior |
| Média das taxas por merchant como taxa geral | Média de razões dá peso igual a merchants pequenos; ratio de somas é a definição financeira |
| Filtro de métrica do MetricFlow (`--where "{{ Metric(...) }} > 0.02"`) | Calcula a métrica sobre toda a história, ignorando o intervalo, e devolveu merchant errado. O corte de 2% é aplicado sobre o resultado (armadilha 6 do SEMANTIC_NOTES) |
| Views SQL com nomes amigáveis | É "SQL livre" com outro nome: o agente ainda escolheria joins e filtros |

## Consequências

- **Positivas:** `mf query --explain` mostra o SQL de cada resposta; tudo reproduzível com
  `scripts/perguntas_semanticas.sh`.
- **Negativas:** MetricFlow local não tem API para o agente; falta camada de serviço (MCP ou
  dbt Cloud Semantic Layer). Sem taxa por transação, não há receita por meio de pagamento.

## Critério de sucesso

As 5 perguntas respondidas pela camada semântica e conferidas com SQL independente sobre o
raw, com resultado idêntico. Reexecutar o script não muda nenhum arquivo em `resultados/`.

## Definition of done

- [x] `semantic/` com semantic models e métricas.
- [x] `resultados/` com comando, SQL e resultado das 5 perguntas.
- [x] `SEMANTIC_NOTES.md` com o que responde, o que não responde, armadilhas e lacunas.
- [x] Saída determinística da pergunta 2 (desempate por merchant).

## Plano de execução

1. [x] Modelar os semantic models sobre os marts.
2. [x] Definir métricas com filtros explícitos.
3. [x] Rodar e conferir as 5 perguntas.
4. [ ] Validar com o negócio: chargeback por coorte × por evento; "volume" = capturadas.
5. [ ] Expor ao agente (MCP ou API) com saved queries e um conjunto de avaliação pergunta → consulta.

## Suposições

> ⚠️ **Suposição:** "merchant X" na pergunta 1 foi exemplificado com M002.
>
> ⚠️ **Suposição:** taxa de chargeback oficial é por coorte; a alternativa está disponível.

## Referências

- [`SEMANTIC_NOTES.md`](../../SEMANTIC_NOTES.md), `semantic/`, `resultados/`.
