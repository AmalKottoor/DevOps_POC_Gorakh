INSERT INTO oee_production_event (
    entity_type,
    entity_id,
    ts,
    product_id,
    order_id,
    count_pulse
)
VALUES (
    :entity_type,
    :entity_id,
    :ts,
    :product_id,
    :order_id,
    :count_pulse
)
RETURNING id;
