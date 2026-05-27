-- Seed initial data for all tables

-- Insert Equipment Data
INSERT INTO app.equipment (id, name, description, location, status)
VALUES
    ('11111111-1111-1111-1111-111111111111', 'CupFilling_Machine_001', 'Cup Filling Machine Line 1', 'Line A', 'active'),
    ('22222222-2222-2222-2222-222222222222', 'CupFilling_Machine_002', 'Cup Filling Machine Line 2', 'Line B', 'active'),
    ('33333333-3333-3333-3333-333333333333', 'Sealing_Machine_001', 'Sealing Machine Line 1', 'Line A', 'active'),
    ('44444444-4444-4444-4444-444444444444', 'Sealing_Machine_002', 'Sealing Machine Line 2', 'Line B', 'inactive'),
    ('55555555-5555-5555-5555-555555555555', 'Packaging_Machine_001', 'Packaging Machine Line 1', 'Line C', 'active')
ON CONFLICT (id) DO NOTHING;

-- Insert Sensor Data
INSERT INTO app.sensor_data (equipment_id, sensor_name, value, unit, quality)
VALUES
    ('11111111-1111-1111-1111-111111111111', 'Temperature', 75.5, 'Celsius', 'good'),
    ('11111111-1111-1111-1111-111111111111', 'Pressure', 2.3, 'Bar', 'good'),
    ('11111111-1111-1111-1111-111111111111', 'Speed', 120.0, 'RPM', 'good'),
    ('22222222-2222-2222-2222-222222222222', 'Temperature', 80.2, 'Celsius', 'good'),
    ('22222222-2222-2222-2222-222222222222', 'Pressure', 2.1, 'Bar', 'good'),
    ('33333333-3333-3333-3333-333333333333', 'Temperature', 65.0, 'Celsius', 'good'),
    ('33333333-3333-3333-3333-333333333333', 'Pressure', 1.8, 'Bar', 'good'),
    ('44444444-4444-4444-4444-444444444444', 'Temperature', 90.0, 'Celsius', 'uncertain'),
    ('55555555-5555-5555-5555-555555555555', 'Temperature', 70.0, 'Celsius', 'good'),
    ('55555555-5555-5555-5555-555555555555', 'Speed', 95.0, 'RPM', 'good')
ON CONFLICT (id) DO NOTHING;

-- Insert Alarms Data
INSERT INTO app.alarms (equipment_id, alarm_name, alarm_priority, alarm_state, message, acknowledged)
VALUES
    ('11111111-1111-1111-1111-111111111111', 'High Temperature', 'high', 'active', 'Temperature exceeded limit on Line A', false),
    ('11111111-1111-1111-1111-111111111111', 'Low Pressure', 'medium', 'active', 'Pressure below minimum on Line A', false),
    ('22222222-2222-2222-2222-222222222222', 'High Temperature', 'high', 'active', 'Temperature exceeded limit on Line B', false),
    ('33333333-3333-3333-3333-333333333333', 'Motor Overload', 'critical', 'active', 'Motor overload detected on Sealing Machine', false),
    ('44444444-4444-4444-4444-444444444444', 'Machine Stopped', 'critical', 'cleared', 'Machine stopped due to maintenance', true),
    ('55555555-5555-5555-5555-555555555555', 'Low Speed', 'low', 'active', 'Speed below normal on Packaging Machine', false)
ON CONFLICT (id) DO NOTHING;
