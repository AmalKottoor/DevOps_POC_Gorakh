INSERT INTO oee_state_event (
    entity_type,
    entity_id,
    state_code,
    start_ts,
    end_ts,
    planned_flag,
    reason_text
)
VALUES (
    :entity_type,
    :entity_id,
    :state_code,
    :start_ts,
    :end_ts,
    :planned_flag,
    :reason_text
)
RETURNING id;

