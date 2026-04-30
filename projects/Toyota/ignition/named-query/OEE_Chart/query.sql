Select a.shiftdate, a.logdatetime, a.shiftid,b.shiftname,a.machineid,
a.availability, a.oee, a.performance, a.quality
from oee a
inner join shiftmaster b on a.shiftid=b.shiftid
where a.machineid =  :machineid 
	AND a.logdatetime BETWEEN  :starttime AND  :endtime 
ORDER BY a.logdatetime ASC
--	AND b.shiftname =  :shift 