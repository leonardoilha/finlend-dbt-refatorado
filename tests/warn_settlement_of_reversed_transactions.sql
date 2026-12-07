/*
    Aviso (não erro): venda estornada ou contestada ANTES da data do repasse e repassada
    mesmo assim, pelo valor cheio. No lote 1 são 115 casos (R$ 9.089,78), quase todos no
    crédito (repasse em D+30). Pode ser dinheiro pago a mais ao merchant ou compensação
    feita fora destes dados: a decisão é do financeiro (ADR-0014). É aviso para não travar a
    execução de 15 minutos por algo que o modelo não pode corrigir.
*/
{{ config(severity='warn') }}

with
    transactions as (
        select *
        from {{ ref('fct_transactions') }}
    )

select
    transaction_id
    , merchant_id
    , payment_method
    , amount_brl
    , current_status
    , settlement_id
    , settlement_date
from transactions
where is_reversed_before_settlement
