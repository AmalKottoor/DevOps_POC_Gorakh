SELECT (oee.oee) as OEE ,
 (oee.availability) as availbility ,
 (oee.performance) as Performance ,
 (oee.quality) as quality 
 
FROM oee 
WHERE oee.logdatetime >= :Start_Date  AND  oee.logdatetime<= :end_time 