# ADR-0020: Taxa de chargeback oficial por evento (regra das bandeiras), coorte como secundária

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 3 (substitui o [ADR-0017](0017-chargeback-duas-regras-e-agente-pergunta.md))
- **Decisores:** Leonardo

## Contexto

O [ADR-0017](0017-chargeback-duas-regras-e-agente-pergunta.md) expôs duas taxas de chargeback
e mandou o agente perguntar a regra a cada consulta. Na revisão do projeto como avaliador,
isso apareceu como falta de decisão: o enunciado pede para decidir, registrar e seguir. No
trimestre do lote 1 (01/10 a 20/11) as duas regras dão respostas diferentes:

| Merchant | Evento (chargebacks registrados no trimestre ÷ vendas do trimestre) | Coorte (chargebacks das vendas do trimestre ÷ vendas do trimestre) |
|---|---|---|
| M003 Farmácia Vida | 6,80% (7 de 103) | 0% |
| M017 Hortifruti Verde | 4,85% (5 de 103) | 2,91% |
| M020 Brinquedos Ludo | 3,95% (3 de 76) | 1,32% |
| M011 Eletro Mais | 3,85% (4 de 104) | 2,88% |
| M016 Sapataria Passo | 3,42% (4 de 117) | 1,71% |
| M010 Academia Forma | 2,97% (3 de 101) | 0,99% |
| **Acima de 2%** | **6 merchants** | **2 merchants** |

Dos 31 chargebacks registrados no trimestre, só 13 são de vendas do próprio trimestre.

## Decisão

A taxa de chargeback oficial é **por evento**: chargebacks registrados no período
(`chargeback_at_brt`), de vendas de qualquer data, sobre transações capturadas no período. A
métrica `chargeback_rate` passa a ter essa definição. A coorte continua disponível como
métrica secundária, `chargeback_rate_by_cohort`, para a pergunta "a qualidade das vendas do
período piorou?". O agente responde com a regra oficial, diz que é a regra das bandeiras e
mostra a coorte em uma linha. Ele não pergunta mais qual regra usar.

Motivos:

1. **É a régua das bandeiras.** Os programas de monitoramento de Visa e Mastercard medem
   chargebacks registrados no mês sobre vendas do mês (a Mastercard usa as vendas do mês
   anterior), e a multa recai sobre a credenciadora. Para Risco, "quem está acima de 2%" quer
   dizer "quem vai dar problema com a bandeira".
2. **A coorte do período corrente sai viciada para baixo.** O chargeback chega semanas depois
   da venda; as vendas de novembro ainda não tiveram tempo de virar chargeback. A coorte só
   sobe com o tempo, então serve para olhar períodos fechados, não para alerta.
3. **Autonomia.** Uma regra padrão auditável é melhor que devolver a decisão a cada pergunta.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Manter o ADR-0017 (agente pergunta) | Resposta mais longa a cada consulta e passa a impressão de que a decisão não foi tomada |
| Coorte como oficial | Subestima o período corrente (2 merchants contra 6) e não bate com a régua das bandeiras |
| Evento com vendas do mês anterior no denominador (Mastercard) | Reproduz só uma bandeira; fica como métrica derivada se Risco precisar conciliar com o relatório dela |
| Só evento, sem coorte | Perde a leitura de qualidade das vendas; o M003 aparece com 6,80% sem nenhum chargeback em venda do trimestre |

## Consequências

- **Positivas:** uma resposta padrão para a pergunta 2, alinhada ao risco real da
  credenciadora; o agente não precisa de protocolo de ambiguidade.
- **Negativas / custos:** numerador e denominador falam de vendas diferentes, então um
  merchant que vendeu menos neste período e recebe chargebacks antigos aparece alto (M003). O
  agente precisa mostrar a coorte junto para esse caso não passar despercebido. Quem usava
  `chargeback_rate` como coorte passa a ver outro número: mudança de definição que precisa de
  aviso.

## Critério de sucesso

- `scripts/perguntas_semanticas.sh` gera `2_chargeback_trimestre.md` (regra oficial, 6
  merchants acima de 2%) e `2b_chargeback_trimestre_por_coorte.md` (2 merchants), com os
  números da tabela acima, conferidos com SQL independente sobre o fato.
- No conjunto de avaliação do agente (quando existir), a pergunta 2 passa se responder com a
  regra das bandeiras e citar a coorte.

## Definition of done

- [x] `chargeback_rate` com a definição por evento; `chargeback_rate_by_cohort` e
      `chargeback_transactions_by_cohort` para a coorte; instruções ao agente nas descrições.
- [x] Pergunta 2 e 2b no script e em `resultados/`.
- [x] `SEMANTIC_NOTES.md`, README, mapa de decisões e diagnóstico atualizados.
- [x] ADR-0017 marcado como substituído.

## Plano de execução

1. [x] Trocar as métricas e as descrições.
2. [x] Regerar e conferir as perguntas 2 e 2b.
3. [x] Atualizar a documentação.

## Suposições

> ⚠️ **Suposição:** a régua de Risco da FinLend segue a das bandeiras (limiar de 2% sobre
> chargebacks registrados no período). Se Risco usar outra régua interna, troca-se a
> definição de `chargeback_rate` e este ADR é substituído.

## Referências

- `semantic/metrics.yml`, `resultados/2_chargeback_trimestre.md`, `resultados/2b_chargeback_trimestre_por_coorte.md`
- [ADR-0017](0017-chargeback-duas-regras-e-agente-pergunta.md), [`SEMANTIC_NOTES.md`](../../SEMANTIC_NOTES.md)
