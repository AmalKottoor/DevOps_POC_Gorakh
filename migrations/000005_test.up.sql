CREATE TABLE IF NOT EXISTS app.production (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    equipment_id UUID REFERENCES app.equipment(id),
    product_name VARCHAR(255),
    quantity INTEGER,
    produced_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
