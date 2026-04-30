SELECT SUM(duration_s) AS maintenance_downtime
FROM oee_state_event
WHERE  planned_flag = TRUE and entity_type = :entity_type and entity_id = :entity_id and oee_state_event.start_ts between :start_ts and :end_ts