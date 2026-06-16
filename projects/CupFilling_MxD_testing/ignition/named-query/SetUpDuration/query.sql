SELECT "Operator ID", "Set Up Duration"
FROM operator_sessions
WHERE "Set Up Duration" IS NOT NULL
ORDER BY "Set Up Duration" DESC
LIMIT 1;
