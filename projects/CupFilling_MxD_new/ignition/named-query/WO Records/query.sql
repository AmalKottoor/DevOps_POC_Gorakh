SELECT *
FROM work_order_history
WHERE "Status" = 'Complete'
AND "Start Date" BETWEEN :StartDate AND :EndDate
AND "End Date" BETWEEN :StartDate AND :EndDate