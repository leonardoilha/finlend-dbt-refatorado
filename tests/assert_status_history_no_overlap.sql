/*
    Regra: os intervalos de uma transação não se sobrepõem e não têm buracos. Cada
    intervalo termina exatamente onde o seguinte começa, e só o último fica aberto.
*/
with
    history as (
        select *
        from {{ ref('int_transaction_status_history') }}
    )

    , with_next as (
        select
            transaction_id
            , status_sequence
            , valid_to_utc
            , lead(valid_from_utc) over (
                partition by transaction_id
                order by status_sequence
            ) as next_valid_from_utc
        from history
    )

select *
from with_next
where valid_to_utc is distinct from next_valid_from_utc
