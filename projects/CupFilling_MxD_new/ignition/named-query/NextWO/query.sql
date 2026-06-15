SELECT "Work Order ID" 
FROM work_order_history 
where "Status" = 'Planned' order by "Creation Date" asc limit 1