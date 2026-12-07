/*
  Regra de negócio crítica: o status atual de uma transação é o do evento mais recente
  por updated_at (desempate pela precedência do status), NUNCA o da última linha que
  chegou (_ingested_at). No lote 1, 212 transações teriam status errado se ordenadas por
  chegada (reentregas atrasadas de 'authorized').

  Recalcula o estado de forma independente (ROW_NUMBER sobre a fonte, sem as agregações
  do fato) e compara conjunto de transações + status atual. Também pega perda ou
  duplicação de transações no fato, inclusive após cargas incrementais.
*/
with expected as (
    select transaction_id, status as current_status
    from (
        select
            transaction_id,
            status,
            row_number() over (
                partition by transaction_id
                order by status_changed_at_utc desc, status_rank desc
            ) as rn
        from {{ ref('stg_transactions__status_events') }}
        where not is_test
    )
    where rn = 1
),

actual as (
    select transaction_id, current_status
    from {{ ref('fct_transactions') }}
)

select 'faltando_no_fato' as problema, * from (select * from expected except select * from actual)
union all
select 'sobrando_no_fato' as problema, * from (select * from actual except select * from expected)
