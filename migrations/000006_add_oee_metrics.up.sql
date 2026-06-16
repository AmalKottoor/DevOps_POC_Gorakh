- FILE: 000006_add_oee_metrics.up.sql
-- PURPOSE: Add OEE (Overall Equipment Effectiveness) tracking
-- ============================================================

CREATE TABLE IF NOT EXISTS app.oee_metrics (
    id              BIGSERIAL PRIMARY KEY,
    equipment_id    UUID NOT NULL,
    shift_date      DATE NOT NULL,
    shift           VARCHAR(20) NOT NULL,

    -- Availability
    planned_time    DECIMAL(6, 2) NOT NULL DEFAULT 480.00,  -- minutes (8 hours)
    downtime        DECIMAL(6, 2) NOT NULL DEFAULT 0.00,
    availability    DECIMAL(5, 2) NOT NULL DEFAULT 100.00,

    -- Performance
    ideal_cycle_time DECIMAL(8, 4) NOT NULL DEFAULT 1.0000,  -- minutes per unit
    total_count     INTEGER NOT NULL DEFAULT 0,
    good_count      INTEGER NOT NULL DEFAULT 0,
    performance     DECIMAL(5, 2) NOT NULL DEFAULT 100.00,

    -- Quality
    defect_count    INTEGER NOT NULL DEFAULT 0,
    quality_rate    DECIMAL(5, 2) NOT NULL DEFAULT 100.00,

    -- OEE
    oee_score       DECIMAL(5, 2) NOT NULL DEFAULT 0.00,

    created_at      TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at      TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT fk_oee_equipment 
        FOREIGN KEY (equipment_id) 
        REFERENCES app.equipment(id) 
        ON DELETE CASCADE,
    CONSTRAINT uq_oee_daily UNIQUE(equipment_id, shift_date, shift)
);

CREATE INDEX IF NOT EXISTS idx_oee_equipment_date 
    ON app.oee_metrics(equipment_id, shift_date DESC);

CREATE INDEX IF NOT EXISTS idx_oee_score 
    ON app.oee_metrics(oee_score, shift_date DESC) 
    WHERE oee_score < 85.00;

-- Function to calculate OEE automatically
CREATE OR REPLACE FUNCTION app.calculate_oee()
RETURNS TRIGGER AS $$
BEGIN
    -- Calculate availability
    IF NEW.planned_time > 0 THEN
        NEW.availability = ((NEW.planned_time - NEW.downtime) / NEW.planned_time) * 100;
    END IF;

    -- Calculate performance
    IF NEW.ideal_cycle_time > 0 AND NEW.planned_time > NEW.downtime THEN
        NEW.performance = (NEW.ideal_cycle_time * NEW.total_count / (NEW.planned_time - NEW.downtime)) * 100;
    END IF;

    -- Calculate quality
    IF NEW.total_count > 0 THEN
        NEW.quality_rate = ((NEW.total_count - NEW.defect_count)::DECIMAL / NEW.total_count) * 100;
    END IF;

    -- Calculate OEE (Availability × Performance × Quality)
    NEW.oee_score = (NEW.availability / 100) * (NEW.performance / 100) * (NEW.quality_rate / 100) * 100;

    -- Clamp values
    NEW.availability = LEAST(GREATEST(NEW.availability, 0), 100);
    NEW.performance = LEAST(GREATEST(NEW.performance, 0), 100);
    NEW.quality_rate = LEAST(GREATEST(NEW.quality_rate, 0), 100);
    NEW.oee_score = LEAST(GREATEST(NEW.oee_score, 0), 100);

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_calculate_oee ON app.oee_metrics;
CREATE TRIGGER trg_calculate_oee
    BEFORE INSERT OR UPDATE ON app.oee_metrics
    FOR EACH ROW
    EXECUTE FUNCTION app.calculate_oee();
