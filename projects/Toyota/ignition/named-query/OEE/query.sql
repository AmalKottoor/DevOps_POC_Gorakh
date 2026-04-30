SELECT avg(oee.oee) as OEE ,
 avg(oee.availability) as availbility ,
 avg(oee.performance) as Performance ,
 avg(oee.quality) as quality 
 
 
FROM oee 
WHERE oee.logdatetime >= :Start_Date  AND  oee.logdatetime<= :end_time 
--avg(oee.oee) as OEE ,
-- avg(oee.performance) as Perform , 
   