# ADR-0017: Taxa de chargeback com duas regras, e o agente pergunta qual usar

- **Status:** Substituída por [ADR-0020](0020-chargeback-regra-padrao-por-evento.md)
- **Data:** 2026-12-07
- **Etapa do desafio:** Parte 3 (substitui o item "taxa de chargeback por coorte" do [ADR-0007](0007-camada-semantica-metricflow.md))
- **Decisores:** Leonardo

## Contexto

O [ADR-0007](0007-camada-semantica-metricflow.md) escolheu a taxa de chargeback **por coorte**
(chargebacks das vendas do período ÷ vendas do período) e deixou a versão por evento só como
contagem (`chargebacks_registered`). Discutindo com os números do trimestre (01/10 a 20/11 no
lote 1), a escolha muda a resposta da pergunta 2:

| Merchant | Coorte | Evento (chargebacks registrados no trimestre ÷ vendas do trimestre) |
|---|---|---|
| M003 Farmácia Vida | 0% (0 de 103) | 6,80% (7 de 103) |
| M017 Hortifruti Verde | 2,91% | 4,85% |
| M011 Eletro Mais | 2,88% | 3,85% |
| M020 Brinquedos Ludo | 1,32% | 3,95% |
| M016 Sapataria Passo | 1,71% | 3,42% |
| M010 Academia Forma | 0,99% | 2,97% |
| **Acima de 2%** | **2 merchants** | **6 merchants** |

Dos 31 chargebacks registrados no trimestre, só 13 são de vendas do próprio trimestre. A regra
oficial é decisão de Risco/produto e ainda não foi tomada.

## Decisão

1. A camada semântica expõe **as duas** taxas como métricas de primeira classe:
   `chargeback_rate` (coorte) e `chargeback_rate_by_event` (evento, ratio de
   `chargebacks_registered` por `captured_transactions`).
2. Enquanto a regra oficial não existir, o agente segue um **protocolo de ambiguidade**
   (escrito na descrição das métricas e no `SEMANTIC_NOTES.md`): consulta as duas, mostra lado
   a lado, explica a diferença em uma frase e **pergunta à pessoa qual regra ela quer usar**.
   Nunca responde só com a versão por evento.
3. Quando Risco/produto decidir, a regra escolhida vira a métrica padrão e a outra continua
   disponível com o nome explícito; o protocolo deixa de ser obrigatório para essa métrica.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Só coorte (ADR-0007) | Esconde uma resposta igualmente defensável; o usuário de Risco pode querer a outra e nunca saber que ela existe |
| Só evento | Numerador e denominador de vendas diferentes; pune merchant por vendas antigas (M003) |
| Agente escolhe sozinho conforme a frase | Regra implícita, não auditável; a mesma pergunta teria respostas diferentes |
| Uma métrica com parâmetro de regra | O MetricFlow não tem parâmetro de métrica; seriam duas métricas de qualquer forma |

## Consequências

- **Positivas:** a ambiguidade fica visível para quem pergunta; a decisão de negócio volta para
  quem é dono dela; as duas respostas saem da camada semântica, com SQL auditável.
- **Negativas / custos:** respostas mais longas para essa pergunta; depende do agente seguir a
  instrução da descrição (precisa entrar no conjunto de avaliação do agente).

## Critério de sucesso

- `scripts/perguntas_semanticas.sh` gera `2_chargeback_trimestre.md` (coorte) e
  `2b_chargeback_trimestre_por_evento.md` (evento) com os números da tabela acima, conferidos
  com SQL independente sobre o fato.
- No conjunto de avaliação do agente (quando existir), a pergunta 2 só passa se a resposta trouxer
  as duas taxas e a pergunta sobre a regra.

## Definition of done

- [x] Métrica `chargeback_rate_by_event` e instrução para o agente nas duas métricas.
- [x] Pergunta 2b no script e em `resultados/`.
- [x] Protocolo de ambiguidade no `SEMANTIC_NOTES.md`.
- [x] Mapa de decisões e README atualizados.
- [ ] Regra oficial decidida por Risco/produto.

## Plano de execução

1. [x] Criar a métrica por evento e as instruções.
2. [x] Gerar e conferir a pergunta 2b.
3. [x] Documentar o protocolo.
4. [ ] Levar a tabela acima para Risco/produto decidir.

## Suposições

> ⚠️ **Suposição:** o agente lê e respeita a descrição das métricas (é o canal que o MetricFlow
> expõe). Se o agente for construído sem acesso a ela, o protocolo precisa ir para o prompt dele.

## Referências

- `semantic/metrics.yml`, `resultados/2_chargeback_trimestre.md`, `resultados/2b_chargeback_trimestre_por_evento.md`
- [ADR-0007](0007-camada-semantica-metricflow.md), [`SEMANTIC_NOTES.md`](../../SEMANTIC_NOTES.md)
