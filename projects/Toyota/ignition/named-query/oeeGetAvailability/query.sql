SELECT oee_state_event.entity_type,
  oee_state_event.entity_id,
  oee_state_event.start_ts,
  oee_state_event.end_ts,
  oee_state_event.duration_s,
  oee_state_event.state_code
FROM oee_state_event
WHERE  entity_type = :entity_type and entity_id = :entity_id and oee_state_event.start_ts between :start_ts and :end_ts and  oee_state_event.state_code = :state_code 
