select  machineid 
from  hirearchyinfo h
where 
h.enterprise =  :enterprise and 
h.site =  :site and 
h.line =  :line and 
h.area =  :area and
h.cell =  :cell and
h.machine =  :machine 