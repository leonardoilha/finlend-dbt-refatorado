# ADR-0001: Registrar decisões em ADRs e num mapa de decisões

- **Status:** Aceita
- **Data:** 2026-12-07
- **Etapa do desafio:** transversal (apoia a Parte 5)
- **Decisores:** Leonardo

## Contexto

O enunciado diz que "não existe resposta certa, existem decisões bem justificadas" e pede um
README com decisões (Parte 5). O README já tem uma tabela de ambiguidades, mas ela registra
**o que** foi decidido, e pouco sobre **as alternativas descartadas**, o critério de sucesso e
o que falta fazer. Isso dificulta a sustentação: quem herdar o projeto (ou o avaliador) não
sabe se uma escolha foi pensada ou foi acaso.

## Decisão

Cada decisão estrutural vira um ADR curto em `docs/adr/`, seguindo o
[template](0000-template.md): contexto, decisão, alternativas descartadas com motivo,
consequências, **critério de sucesso mensurável**, **definition of done** e **plano de
execução** em etapas. O [`docs/roadmap_decisoes.md`](../roadmap_decisoes.md) é o mapa que liga
cada etapa do desafio aos seus ADRs e lista as decisões ainda em aberto.

ADRs são imutáveis depois de aceitos: mudar de ideia gera um ADR novo que substitui o antigo.

## Alternativas consideradas

| Alternativa | Por que foi descartada |
|---|---|
| Só o README (Parte 5) | Já existe e continua como resumo. Sozinho, mistura decisão, prova e plano, e não mostra alternativas nem status (aceita × proposta) |
| Comentários no código | Bons para o "como" local (e continuam lá), ruins para decisões que atravessam vários modelos, como a janela incremental |
| Wiki / documento externo | Sai do repositório, não é revisado no PR e envelhece separado do código |

## Consequências

- **Positivas:** a justificativa fica versionada junto com o código; o PR que muda uma
  decisão muda o ADR. Facilita planejar com IA: o plano de execução do ADR vira a lista de
  tarefas a seguir.
- **Negativas:** mais texto para manter. Mitigação: ADR curto, e o README aponta para eles em
  vez de repetir.

## Critério de sucesso

Toda linha da tabela de decisões do README e todo item de "O que faria com mais tempo" tem um
ADR correspondente, e cada ADR tem pelo menos uma alternativa descartada com motivo.

## Definition of done

- [x] Template em `docs/adr/0000-template.md`.
- [x] ADRs das decisões já tomadas (0002 a 0007).
- [x] ADRs das melhorias propostas (0008 a 0011), com status "Proposta".
- [x] `docs/roadmap_decisoes.md` com o mapa por etapa.
- [x] README aponta para `docs/adr/` e para o roadmap.

## Plano de execução

1. [x] Levantar as decisões espalhadas no README, `SEMANTIC_NOTES.md` e comentários dos modelos.
2. [x] Escrever um ADR por decisão, com alternativas e critério de sucesso.
3. [x] Montar o mapa por etapa e a lista de decisões pendentes.
4. [ ] Leonardo revisar os ADRs e ajustar à própria voz antes da entrega.

## Suposições

> ⚠️ **Suposição:** o avaliador lê `docs/`. Por isso o README continua autossuficiente e os
> ADRs aprofundam.

## Referências

- Michael Nygard, "Documenting Architecture Decisions" (formato original de ADR).
- [`README.md`](../../README.md), Parte 5.
