/*
    Regra: todo intervalo fechado termina depois de começar (valid_to > valid_from).
    Um intervalo de duração zero indicaria dois status diferentes no mesmo updated_at.
    Ver docs/adr/0012-historico-de-status-com-valid-from-valid-to.md.
*/
with
    history as (
        select *
        from {{ ref('fct_transaction_status_history') }}
    )

select
    transaction_id
    , status
    , valid_from_utc
    , valid_to_utc
from history
where valid_to_utc is not null
    and valid_to_utc <= valid_from_utc
