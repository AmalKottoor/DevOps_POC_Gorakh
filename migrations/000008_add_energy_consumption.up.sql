-- 000008_add_energy_consumption.up.sql
-- Energy monitoring per equipment

CREATE TABLE IF NOT EXISTS app.energy_consumption (
    id              BIGSERIAL PRIMARY KEY,
    equipment_id    UUID NOT NULL,
    meter_id        VARCHAR(50) NOT NULL,
    energy_type     VARCHAR(20) NOT NULL
        CHECK (energy_type IN ('electricity', 'gas', 'steam', 'water', 'compressed_air')),
    reading_value   DECIMAL(15, 4) NOT NULL,
    unit            VARCHAR(20) NOT NULL DEFAULT 'kWh',
    cost_per_unit   DECIMAL(10, 4),
    total_cost      DECIMAL(15, 4),
    reading_time    TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_energy_equipment FOREIGN KEY (equipment_id)
        REFERENCES app.equipment(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_energy_equipment_time ON app.energy_consumption(equipment_id, reading_time DESC);
CREATE INDEX IF NOT EXISTS idx_energy_type_date ON app.energy_consumption(energy_type, reading_time DESC);
