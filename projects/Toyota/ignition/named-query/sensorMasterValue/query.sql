INSERT INTO sensormaster (
	machineid ,
	equipmenttagid,
	equipment,
	sensortagid,
	sensorname,
	sensortype,
	unit,
	lowlimit,
	highlimit
	)
VALUES (
	:machineid ,
	:equipmenttagid,
	:equipment,
	:sensortagid,
	:sensorname,
	:sensortype,
	CASE WHEN :unit = ''THEN NULL ELSE :unit END,
	NULLIF(trim(:lowlimit), '')::double precision,
    NULLIF(trim(:highlimit), '')::double precision
 );