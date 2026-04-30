SELECT SUM(oee_quality_event.qty) AS quality_product_count
FROM oee_quality_event
WHERE oee_quality_event.entity_type =  :entity_type  and oee_quality_event.entity_id =  :entity_id  and oee_quality_event.is_good = TRUE and oee_quality_event.start_ts >=  :start_ts AND oee_quality_event.end_ts < :end_ts