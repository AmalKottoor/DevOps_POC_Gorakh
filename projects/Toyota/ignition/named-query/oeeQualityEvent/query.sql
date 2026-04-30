INSERT INTO oee_quality_event (
    entity_type,
    entity_id,
    start_ts,
    end_ts,
    product_id,
    order_id,
    is_good,
    qty,
    scrap_reason
)
VALUES (
    :entity_type,
    :entity_id,
    :start_ts,
    :end_ts,
    :product_id,
    :order_id,
    :is_good,
    :qty,
    :scrap_reason
)
RETURNING id;

