INSERT INTO public.sensorvalue (
    edgereadtime, 
    value,
    sensorid 
)
VALUES (
	':edgeReadTime',
	':sensorValue',
	:sensorID 
);