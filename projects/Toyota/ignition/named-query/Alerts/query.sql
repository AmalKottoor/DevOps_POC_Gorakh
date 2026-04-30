SELECT
hi.machine AS machine_name,
ah.alerttype AS alerttype, 
ah.occurredstarttime AS Occured_Start_Time,
ah.occurreenddtime AS Occured_End_Time,
(EXTRACT(day FROM COALESCE(ah.occurreenddtime,current_timestamp) - ah.occurredstarttime):: int || ' days ' ||
EXTRACT(hour FROM COALESCE(ah.occurreenddtime,current_timestamp) - ah.occurredstarttime):: int || ' hrs ' ||
EXTRACT(minute FROM COALESCE(ah.occurreenddtime,current_timestamp) - ah.occurredstarttime):: int || ' mins ' ||
EXTRACT(second FROM COALESCE(ah.occurreenddtime,current_timestamp) - ah.occurredstarttime):: int || ' sec') AS Duration,
COALESCE(NULL::text,'')AS genai,
json_build_object(
	'enterprise',hi.enterprise,
	'site',hi.site,
	'line',hi.line,
	'area',hi.area,
	'cell',hi.cell,
	'machine',hi.machine,
	'alerttype',ah.alerttype
	)AS payload
FROM public.alerthistory AS ah
JOIN public.hirearchyinfo AS hi
ON ah.machineid = hi.machineid
WHERE (ah.occurredstarttime Between  CAST( :starttime AS timestamp) AND  CAST( :endtime AS timestamp) And ah.alerttype ILIKE '%' || :equipfilter || '%')
AND hi.enterprise = COALESCE(:enterprise, hi.enterprise)
AND hi.site = COALESCE(CASE WHEN :site = ''THEN NULL ELSE :site END, hi.site)
AND hi.area = COALESCE(CASE WHEN :area = ''THEN NULL ELSE :area END, hi.area)
AND hi.line  = COALESCE(CASE WHEN :line  = ''THEN NULL ELSE :line END, hi.line )
AND hi.cell = COALESCE(CASE WHEN :cell = ''THEN NULL ELSE :cell END,hi.cell)
AND hi.machine = COALESCE(CASE WHEN :machine = ''THEN NULL ELSE :machine END,hi.machine)
ORDER BY  ah.occurreenddtime desc NULLS FIRST, ah.occurredstarttime DESC;