-- Delete old duplicate data
DELETE FROM app.sensor_data;
DELETE FROM app.alarms;

-- Reinsert sensor data with fixed IDs
INSERT INTO app.sensor_data (id, equipment_id, sensor_name, value, unit, quality)
VALUES
    ('a1111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', 'Temperature', 75.5, 'Celsius', 'good'),
    ('a2222222-2222-2222-2222-222222222222', '11111111-1111-1111-1111-111111111111', 'Pressure', 2.3, 'Bar', 'good'),
    ('a3333333-3333-3333-3333-333333333333', '11111111-1111-1111-1111-111111111111', 'Speed', 120.0, 'RPM', 'good'),
    ('a4444444-4444-4444-4444-444444444444', '22222222-2222-2222-2222-222222222222', 'Temperature', 80.2, 'Celsius', 'good'),
    ('a5555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222', 'Pressure', 2.1, 'Bar', 'good'),
    ('a6666666-6666-6666-6666-666666666666', '33333333-3333-3333-3333-333333333333', 'Temperature', 65.0, 'Celsius', 'good'),
    ('a7777777-7777-7777-7777-777777777777', '33333333-3333-3333-3333-333333333333', 'Pressure', 1.8, 'Bar', 'good'),
    ('a8888888-8888-8888-8888-888888888888', '44444444-4444-4444-4444-444444444444', 'Temperature', 90.0, 'Celsius', 'uncertain'),
    ('a9999999-9999-9999-9999-999999999999', '55555555-5555-5555-5555-555555555555', 'Temperature', 70.0, 'Celsius', 'good'),
    ('a0000000-0000-0000-0000-000000000000', '55555555-5555-5555-5555-555555555555', 'Speed', 95.0, 'RPM', 'good')
ON CONFLICT (id) DO NOTHING;

-- Reinsert alarms with fixed IDs
INSERT INTO app.alarms (id, equipment_id, alarm_name, alarm_priority, alarm_state, message, acknowledged)
VALUES
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '11111111-1111-1111-1111-111111111111', 'High Temperature', 'high', 'active', 'Temperature exceeded limit on Line A', false),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '11111111-1111-1111-1111-111111111111', 'Low Pressure', 'medium', 'active', 'Pressure below minimum on Line A', false),
    ('cccccccc-cccc-cccc-cccc-cccccccccccc', '22222222-2222-2222-2222-222222222222', 'High Temperature', 'high', 'active', 'Temperature exceeded limit on Line B', false),
    ('dddddddd-dddd-dddd-dddd-dddddddddddd', '33333333-3333-3333-3333-333333333333', 'Motor Overload', 'critical', 'active', 'Motor overload detected on Sealing Machine', false),
    ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', '44444444-4444-4444-4444-444444444444', 'Machine Stopped', 'critical', 'cleared', 'Machine stopped due to maintenance', true),
    ('ffffffff-ffff-ffff-ffff-ffffffffffff', '55555555-5555-5555-5555-555555555555', 'Low Speed', 'low', 'active', 'Speed below normal on Packaging Machine', false)
ON CONFLICT (id) DO NOTHING;
