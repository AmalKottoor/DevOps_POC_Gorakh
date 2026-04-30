SELECT SUM(count_pulse) AS produced_count
FROM oee_production_event
WHERE  entity_id =  :entity_id and entity_type =  :entity_type and oee_production_event.ts >= :start_ts AND oee_production_event.ts < :end_ts
